/*
 * Remote SSH Execution Tool (`remote_bash`).
 * Executes Linux/macOS shell commands on user-configured remote servers over native SSH-2.0,
 * with multi-host management (`list` / `test` / `exec` + `server` routing) and safe credential redaction.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import common from '@ohos.app.ability.common';
import { SshExecNativeRequest, SshExecNativeResult, sshExecNative } from '../../common/NativeBridge';
import { AgentConfigStore } from '../AgentConfigStore';
import {
  RemoteServerConfig,
  ToolDefinition,
  ToolFunctionDefinition,
  ToolParameters,
  ToolProperty,
  ToolResult
} from '../types';

export type RemoteSshRunner = (req: SshExecNativeRequest) => Promise<SshExecNativeResult>;

interface SanitizedServerSummary {
  id: string;
  name: string;
  description: string;
  host: string;
  port: number;
  username: string;
  defaultWorkDir: string;
  enabled: boolean;
  isDefault: boolean;
  authMode: string;
  hasPinnedFingerprint: boolean;
}

interface MultiTestOutcome {
  server: RemoteServerConfig;
  res: SshExecNativeResult;
}

export class RemoteBashTool {
  private static customRunner: RemoteSshRunner | null = null;

  static setCustomRunner(runner: RemoteSshRunner | null): void {
    RemoteBashTool.customRunner = runner;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Action to perform: "exec" (default, run a shell command on a target SSH server), "list" (list all configured SSH servers without exposing secrets), or "test" (check SSH connectivity for one target or all enabled servers).'
      ),
      'server': new ToolProperty(
        'string',
        'Optional SSH server selector (id, name, user@host:port, host:port, or host). Omit to use the default enabled server (or test all enabled servers when action="test").'
      ),
      'command': new ToolProperty(
        'string',
        'The shell command to execute on the target remote SSH server (required when action="exec"; supports python3, node, npm, git, compilers, etc.).'
      ),
      'work_dir': new ToolProperty(
        'string',
        'Optional working directory on the remote server (overrides the target server defaultWorkDir).'
      ),
      'timeout_seconds': new ToolProperty(
        'number',
        'Optional SSH connect + command execution timeout in seconds (3-300, default: 30).'
      )
    };
    const params = new ToolParameters(props, []);
    const func = new ToolFunctionDefinition(
      'remote_bash',
      'Query configured SSH servers (action="list"), test connectivity (action="test"), or execute commands on a specific or default remote Linux/macOS SSH server (action="exec", default) over native SSH-2.0. Supports concurrent multi-host execution.',
      params
    );
    return new ToolDefinition(func);
  }

  static clampTimeoutSeconds(raw?: number, defaultValue?: number): number {
    const fallback = defaultValue !== undefined ? defaultValue : 30;
    if (typeof raw !== 'number' || Number.isNaN(raw) || !Number.isFinite(raw)) {
      return fallback;
    }
    const rounded = Math.round(raw);
    if (rounded < 3) {
      return 3;
    }
    if (rounded > 300) {
      return 300;
    }
    return rounded;
  }

  static wrapCommandWithWorkDir(command: string, workDir: string): string {
    const trimmedDir = (workDir ?? '').trim();
    if (trimmedDir.length === 0) {
      return command;
    }
    const safeDir = trimmedDir.replace(/'/g, "'\\''");
    return `cd '${safeDir}' && (${command})`;
  }

  static getAuthMode(cfg: RemoteServerConfig): string {
    const hasPassword = (cfg.password ?? '').length > 0;
    const hasKey = (cfg.privateKeyPem ?? '').trim().length > 0;
    if (hasPassword && hasKey) {
      return 'password+key';
    }
    if (hasKey) {
      return 'key';
    }
    if (hasPassword) {
      return 'password';
    }
    return 'missing';
  }

  static validateServerCredentials(cfg: RemoteServerConfig): string {
    const label = cfg.name && cfg.name.trim().length > 0 ? `"${cfg.name.trim()}" (${cfg.id})` : cfg.id;
    if (!cfg.host || cfg.host.trim().length === 0 || !cfg.username || cfg.username.trim().length === 0) {
      return `Remote SSH server ${label} is missing host or username. Please complete it in 设置 -> 本地 Linux / SSH.`;
    }
    if ((!cfg.password || cfg.password.length === 0) && (!cfg.privateKeyPem || cfg.privateKeyPem.trim().length === 0)) {
      return `Remote SSH server ${label} has no password or PEM private key configured. Please add credentials in 设置 -> 本地 Linux / SSH.`;
    }
    return '';
  }

  static formatServerList(servers: RemoteServerConfig[], defaultServerId: string): string {
    if (servers.length === 0) {
      return 'No remote SSH servers configured. Ask the user to add one in 设置 -> 本地 Linux / SSH.';
    }
    let enabledCount = 0;
    const summaries: SanitizedServerSummary[] = [];
    for (let i = 0; i < servers.length; i++) {
      const s = servers[i];
      if (s.enabled) {
        enabledCount += 1;
      }
      summaries.push({
        id: s.id,
        name: s.name,
        description: s.description,
        host: s.host,
        port: s.port,
        username: s.username,
        defaultWorkDir: s.defaultWorkDir,
        enabled: s.enabled,
        isDefault: s.id === defaultServerId,
        authMode: RemoteBashTool.getAuthMode(s),
        hasPinnedFingerprint: (s.expectedFingerprint ?? '').trim().length > 0
      });
    }
    const defLabel = defaultServerId.length > 0 ? defaultServerId : 'none';
    return `Configured SSH servers (${servers.length} total, ${enabledCount} enabled, default: ${defLabel}):\n${JSON.stringify(summaries, null, 2)}`;
  }

  static formatRemoteResult(
    host: string,
    port: number,
    res: SshExecNativeResult,
    serverName?: string,
    serverId?: string
  ): string {
    const parts: string[] = [];
    const out = (res.output ?? '').trimEnd();
    const errOut = (res.stderrOutput ?? '').trimEnd();
    if (out.length > 0) {
      parts.push(out);
    }
    if (errOut.length > 0) {
      parts.push(`[stderr]\n${errOut}`);
    }
    const hostLabel = (serverName !== undefined && serverName.trim().length > 0)
      ? `${serverName.trim()} (${host}:${port})`
      : `${host}:${port}`;
    const idPart = (serverId !== undefined && serverId.trim().length > 0)
      ? ` | id: ${serverId.trim()}`
      : '';
    const meta = `[SSH ${hostLabel}${idPart} | Exit: ${res.exitCode}${res.hostFingerprint ? ' | ' + res.hostFingerprint : ''}]`;
    parts.push(meta);
    return parts.join('\n\n');
  }

  static async testConnection(cfg: RemoteServerConfig, timeoutSeconds?: number): Promise<SshExecNativeResult> {
    const runner: RemoteSshRunner = RemoteBashTool.customRunner ?? sshExecNative;
    const effectiveTimeout = RemoteBashTool.clampTimeoutSeconds(timeoutSeconds, 12);
    const req: SshExecNativeRequest = {
      host: cfg.host.trim(),
      port: cfg.port > 0 && cfg.port <= 65535 ? cfg.port : 22,
      username: cfg.username.trim(),
      password: cfg.password,
      privateKeyPem: cfg.privateKeyPem,
      command: 'uname -a && pwd && id',
      expectedFingerprint: (cfg.expectedFingerprint ?? '').trim(),
      timeoutSeconds: effectiveTimeout
    };
    return await runner(req);
  }

  private static async ensureConfigLoaded(): Promise<void> {
    const store = AgentConfigStore.getInstance();
    if (store.isLoaded()) {
      return;
    }
    try {
      const ctx = AppStorage.get<common.Context>('abilityContext');
      if (ctx !== undefined) {
        await store.ensureLoaded(ctx);
      }
    } catch (_err) {
      // Headless unit test environment without AppStorage
    }
  }

  private static async handleTestAction(
    toolCallId: string,
    selector: string,
    timeoutSeconds: number
  ): Promise<ToolResult> {
    const store = AgentConfigStore.getInstance();

    if (selector.length > 0) {
      const resolved = store.resolveRemoteServer(selector, true);
      if (resolved.server === null) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: resolved.error,
          isError: true
        };
      }
      const cfg = resolved.server;
      const credErr = RemoteBashTool.validateServerCredentials(cfg);
      if (credErr.length > 0) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: credErr,
          isError: true
        };
      }
      const effectivePort = cfg.port > 0 && cfg.port <= 65535 ? cfg.port : 22;
      try {
        const sshRes = await RemoteBashTool.testConnection(cfg, timeoutSeconds);
        const formatted = RemoteBashTool.formatRemoteResult(cfg.host.trim(), effectivePort, sshRes, cfg.name, cfg.id);
        const disabledNote = cfg.enabled ? '' : 'Note: this server is currently disabled in settings.\n\n';
        if (sshRes.ok) {
          return {
            toolCallId: toolCallId,
            toolName: 'remote_bash',
            output: `${disabledNote}${formatted}`,
            isError: false
          };
        }
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: `${disabledNote}${formatted}`,
          error: sshRes.error.length > 0 ? sshRes.error : `SSH test failed with exit code ${sshRes.exitCode}`,
          isError: true
        };
      } catch (err) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: `SSH test error on "${cfg.name}": ${err}`,
          isError: true
        };
      }
    }

    const targets = store.getEnabledRemoteServers();
    if (targets.length === 0) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: store.formatAvailableServersHint(false),
        isError: true
      };
    }

    const promises: Promise<MultiTestOutcome>[] = [];
    for (let i = 0; i < targets.length; i++) {
      const srv = targets[i];
      const runOne = async (): Promise<MultiTestOutcome> => {
        const credErr = RemoteBashTool.validateServerCredentials(srv);
        if (credErr.length > 0) {
          return {
            server: srv,
            res: {
              ok: false,
              exitCode: -1,
              output: '',
              stderrOutput: '',
              error: credErr,
              hostFingerprint: ''
            }
          };
        }
        try {
          const res = await RemoteBashTool.testConnection(srv, timeoutSeconds);
          return { server: srv, res: res };
        } catch (err) {
          return {
            server: srv,
            res: {
              ok: false,
              exitCode: -1,
              output: '',
              stderrOutput: '',
              error: `${err}`,
              hostFingerprint: ''
            }
          };
        }
      };
      promises.push(runOne());
    }

    const outcomes = await Promise.all(promises);
    let okCount = 0;
    const lines: string[] = [];
    for (let i = 0; i < outcomes.length; i++) {
      const item = outcomes[i];
      const s = item.server;
      const r = item.res;
      if (r.ok) {
        okCount += 1;
        const firstLine = (r.output ?? '').trim().split('\n')[0] || 'connected';
        lines.push(`[OK] ${s.name} (id: ${s.id}, ${s.username}@${s.host}:${s.port}) -> ${firstLine}`);
      } else {
        const reason = r.error && r.error.length > 0 ? r.error : `exit ${r.exitCode}`;
        lines.push(`[FAIL] ${s.name} (id: ${s.id}, ${s.username}@${s.host}:${s.port}) -> ${reason}`);
      }
    }
    const header = `SSH connectivity check (${okCount}/${outcomes.length} reachable):`;
    const body = `${header}\n${lines.join('\n')}`;
    if (okCount === 0) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: body,
        error: `All ${outcomes.length} enabled SSH server(s) failed connectivity check.`,
        isError: true
      };
    }
    return {
      toolCallId: toolCallId,
      toolName: 'remote_bash',
      output: body,
      isError: false
    };
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    await RemoteBashTool.ensureConfigLoaded();

    const rawAction = typeof args['action'] === 'string' ? (args['action'] as string).trim().toLowerCase() : 'exec';
    const action = rawAction.length > 0 ? rawAction : 'exec';
    const selector = typeof args['server'] === 'string' ? (args['server'] as string).trim() : '';
    const store = AgentConfigStore.getInstance();

    if (action === 'list') {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: RemoteBashTool.formatServerList(store.getRemoteServers(), store.getDefaultServerId()),
        isError: false
      };
    }

    if (action === 'test') {
      const testTimeout = RemoteBashTool.clampTimeoutSeconds(args['timeout_seconds'] as number | undefined, 12);
      return await RemoteBashTool.handleTestAction(toolCallId, selector, testTimeout);
    }

    if (action !== 'exec') {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: `Unsupported remote_bash action "${action}". Supported actions: "exec", "list", "test".`,
        isError: true
      };
    }

    const command = typeof args['command'] === 'string' ? (args['command'] as string) : '';
    if (command.trim().length === 0) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: 'Parameter "command" cannot be empty when action="exec". Use action="list" to inspect configured SSH servers.',
        isError: true
      };
    }

    const resolved = store.resolveRemoteServer(selector, false);
    if (resolved.server === null) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: resolved.error,
        isError: true
      };
    }

    const cfg = resolved.server;
    const credErr = RemoteBashTool.validateServerCredentials(cfg);
    if (credErr.length > 0) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: credErr,
        isError: true
      };
    }

    const argWorkDir = typeof args['work_dir'] === 'string' ? (args['work_dir'] as string).trim() : '';
    const effectiveWorkDir = argWorkDir.length > 0 ? argWorkDir : cfg.defaultWorkDir;
    const finalCommand = RemoteBashTool.wrapCommandWithWorkDir(command, effectiveWorkDir);
    const timeoutSeconds = RemoteBashTool.clampTimeoutSeconds(args['timeout_seconds'] as number | undefined, 30);
    const effectivePort = cfg.port > 0 && cfg.port <= 65535 ? cfg.port : 22;

    try {
      const runner: RemoteSshRunner = RemoteBashTool.customRunner ?? sshExecNative;
      const sshRes = await runner({
        host: cfg.host.trim(),
        port: effectivePort,
        username: cfg.username.trim(),
        password: cfg.password,
        privateKeyPem: cfg.privateKeyPem,
        command: finalCommand,
        expectedFingerprint: (cfg.expectedFingerprint ?? '').trim(),
        timeoutSeconds: timeoutSeconds
      });

      const formatted = RemoteBashTool.formatRemoteResult(
        cfg.host.trim(),
        effectivePort,
        sshRes,
        cfg.name,
        cfg.id
      );
      if (sshRes.ok) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: formatted,
          isError: false
        };
      }
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: formatted,
        error: sshRes.error.length > 0 ? sshRes.error : `Remote command failed with exit code ${sshRes.exitCode}`,
        isError: true
      };
    } catch (err) {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: `SSH execution error on "${cfg.name}": ${err}`,
        isError: true
      };
    }
  }
}
