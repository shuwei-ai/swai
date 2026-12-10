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

const BASE64_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const CHUNK_CHAR_LIMIT: number = 1536;
const LARGE_COMMAND_CHAR_THRESHOLD: number = 1800;
const MAX_TRANSIENT_RETRIES: number = 2;

interface ParsedHeredocWrite {
  targetPath: string;
  content: string;
  append: boolean;
}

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
        'Action to perform: "exec" (default, run a shell command on a target SSH server; automatically chunks large/special-character file writes), "write_file" (safely write or append text/files via Base64 chunks with byte verification), "list" (list all configured SSH servers without exposing secrets), or "test" (check SSH connectivity for one target or all enabled servers).'
      ),
      'server': new ToolProperty(
        'string',
        'Optional SSH server selector (id, name, user@host:port, host:port, or host). Omit to use the default enabled server (or test all enabled servers when action="test").'
      ),
      'command': new ToolProperty(
        'string',
        'The shell command to execute on the target remote SSH server (required when action="exec"; supports python3, node, npm, git, compilers, etc.). Keep single commands concise; use write_file or chunked writes for long multi-line text with special characters.'
      ),
      'path': new ToolProperty(
        'string',
        'Target file path on the remote server (required when action="write_file").'
      ),
      'content': new ToolProperty(
        'string',
        'Text content to write or append to the target file (used when action="write_file").'
      ),
      'append': new ToolProperty(
        'boolean',
        'When action="write_file", set to true to append content instead of overwriting (default: false).'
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
      'Query configured SSH servers (action="list"), test connectivity (action="test"), safely write long/special-character files via chunked Base64 (action="write_file"), or execute commands on a remote Linux/macOS SSH server (action="exec", default) over native SSH-2.0.',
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

  static escapeSingleQuotes(raw: string): string {
    return raw.replace(/'/g, "'\\''");
  }

  static encodeUtf8Base64(text: string): string {
    const bytes: number[] = [];
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code < 0x80) {
        bytes.push(code);
      } else if (code < 0x800) {
        bytes.push(0xc0 | (code >> 6));
        bytes.push(0x80 | (code & 0x3f));
      } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
        const next = text.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          const cp = 0x10000 + (((code - 0xd800) << 10) | (next - 0xdc00));
          i += 1;
          bytes.push(0xf0 | (cp >> 18));
          bytes.push(0x80 | ((cp >> 12) & 0x3f));
          bytes.push(0x80 | ((cp >> 6) & 0x3f));
          bytes.push(0x80 | (cp & 0x3f));
          continue;
        }
        bytes.push(0xe0 | (code >> 12));
        bytes.push(0x80 | ((code >> 6) & 0x3f));
        bytes.push(0x80 | (code & 0x3f));
      } else {
        bytes.push(0xe0 | (code >> 12));
        bytes.push(0x80 | ((code >> 6) & 0x3f));
        bytes.push(0x80 | (code & 0x3f));
      }
    }

    let out = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0 = bytes[i];
      const hasB1 = i + 1 < bytes.length;
      const hasB2 = i + 2 < bytes.length;
      const b1 = hasB1 ? bytes[i + 1] : 0;
      const b2 = hasB2 ? bytes[i + 2] : 0;
      const triple = (b0 << 16) | (b1 << 8) | b2;
      out += BASE64_ALPHABET.charAt((triple >> 18) & 0x3f);
      out += BASE64_ALPHABET.charAt((triple >> 12) & 0x3f);
      out += hasB1 ? BASE64_ALPHABET.charAt((triple >> 6) & 0x3f) : '=';
      out += hasB2 ? BASE64_ALPHABET.charAt(triple & 0x3f) : '=';
    }
    return out;
  }

  static splitIntoChunks(raw: string, chunkSize: number = CHUNK_CHAR_LIMIT): string[] {
    const safeSize = chunkSize > 128 ? chunkSize : CHUNK_CHAR_LIMIT;
    if (raw.length === 0) {
      return [''];
    }
    const chunks: string[] = [];
    for (let i = 0; i < raw.length; i += safeSize) {
      chunks.push(raw.slice(i, i + safeSize));
    }
    return chunks;
  }

  static hasRiskyShellChars(text: string): boolean {
    for (let i = 0; i < text.length; i++) {
      const ch = text.charAt(i);
      if (ch === '`' || ch === '$' || ch === '\\' || ch === '\n' || ch === '\r') {
        return true;
      }
    }
    return false;
  }

  static parseHeredocWriteCommand(command: string): ParsedHeredocWrite | null {
    const trimmed = command.trimStart();
    // Match optional prefix like "mkdir -p dir && cat <<'EOF' > path" or "cat <<EOF > path"
    const match = /^(?:[^\n]*&&\s*)?cat\s+<<\s*['"]?([A-Za-z0-9_.-]+)['"]?\s*(>>?)\s*([^\s;&|]+)\s*\r?\n([\s\S]*?)\r?\n\1\s*$/m.exec(trimmed);
    if (!match) {
      return null;
    }
    const op = match[2];
    const targetPath = match[3].trim();
    const body = match[4];
    if (!targetPath || targetPath.indexOf('$') >= 0 || targetPath.indexOf('`') >= 0) {
      return null;
    }
    return {
      targetPath: targetPath,
      content: body,
      append: op === '>>'
    };
  }

  static isTransientDisconnectError(errMsg: string): boolean {
    const lower = (errMsg ?? '').toLowerCase();
    return (
      lower.indexOf('closed ssh connection unexpectedly') >= 0 ||
      lower.indexOf('connection reset') >= 0 ||
      lower.indexOf('broken pipe') >= 0 ||
      lower.indexOf('socket recv error') >= 0 ||
      lower.indexOf('socket send error') >= 0
    );
  }

  private static async runSingleSshCommand(
    cfg: RemoteServerConfig,
    port: number,
    command: string,
    timeoutSeconds: number,
    allowTransientRetry: boolean
  ): Promise<SshExecNativeResult> {
    const runner: RemoteSshRunner = RemoteBashTool.customRunner ?? sshExecNative;
    const req: SshExecNativeRequest = {
      host: cfg.host.trim(),
      port: port,
      username: cfg.username.trim(),
      password: cfg.password,
      privateKeyPem: cfg.privateKeyPem,
      command: command,
      expectedFingerprint: (cfg.expectedFingerprint ?? '').trim(),
      timeoutSeconds: timeoutSeconds
    };

    let lastRes = await runner(req);
    if (!allowTransientRetry || lastRes.ok) {
      return lastRes;
    }

    for (let attempt = 1; attempt <= MAX_TRANSIENT_RETRIES; attempt++) {
      if (!RemoteBashTool.isTransientDisconnectError(lastRes.error)) {
        break;
      }
      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), attempt * 350);
      });
      lastRes = await runner(req);
      if (lastRes.ok) {
        break;
      }
    }
    return lastRes;
  }

  private static async writeFileInChunks(
    cfg: RemoteServerConfig,
    port: number,
    targetPath: string,
    content: string,
    append: boolean,
    workDir: string,
    timeoutSeconds: number
  ): Promise<{ ok: boolean; exitCode: number; output: string; stderrOutput: string; error: string; hostFingerprint: string }> {
    const safePath = RemoteBashTool.escapeSingleQuotes(targetPath.trim());
    const dirMatch = /^(.*)\/[^/]+$/.exec(targetPath.trim());
    const parentDir = dirMatch && dirMatch[1].length > 0 ? RemoteBashTool.escapeSingleQuotes(dirMatch[1]) : '';

    if (!append) {
      const initCmd = parentDir.length > 0
        ? `mkdir -p '${parentDir}' && : > '${safePath}'`
        : `: > '${safePath}'`;
      const initWrapped = RemoteBashTool.wrapCommandWithWorkDir(initCmd, workDir);
      const initRes = await RemoteBashTool.runSingleSshCommand(cfg, port, initWrapped, timeoutSeconds, true);
      if (!initRes.ok) {
        return {
          ok: false,
          exitCode: initRes.exitCode,
          output: initRes.output,
          stderrOutput: initRes.stderrOutput,
          error: initRes.error.length > 0 ? initRes.error : 'Failed to initialize target file',
          hostFingerprint: initRes.hostFingerprint
        };
      }
    } else if (parentDir.length > 0) {
      const mkdirWrapped = RemoteBashTool.wrapCommandWithWorkDir(`mkdir -p '${parentDir}'`, workDir);
      const mkdirRes = await RemoteBashTool.runSingleSshCommand(cfg, port, mkdirWrapped, timeoutSeconds, true);
      if (!mkdirRes.ok) {
        return {
          ok: false,
          exitCode: mkdirRes.exitCode,
          output: mkdirRes.output,
          stderrOutput: mkdirRes.stderrOutput,
          error: mkdirRes.error.length > 0 ? mkdirRes.error : 'Failed to create parent directory',
          hostFingerprint: mkdirRes.hostFingerprint
        };
      }
    }

    const chunks = RemoteBashTool.splitIntoChunks(content, CHUNK_CHAR_LIMIT);
    let lastFingerprint = '';
    for (let i = 0; i < chunks.length; i++) {
      const b64 = RemoteBashTool.encodeUtf8Base64(chunks[i]);
      const appendCmd = `printf '%s' '${b64}' | base64 -d >> '${safePath}'`;
      const wrapped = RemoteBashTool.wrapCommandWithWorkDir(appendCmd, workDir);
      const chunkRes = await RemoteBashTool.runSingleSshCommand(cfg, port, wrapped, timeoutSeconds, true);
      if (chunkRes.hostFingerprint.length > 0) {
        lastFingerprint = chunkRes.hostFingerprint;
      }
      if (!chunkRes.ok) {
        const errDetail = chunkRes.error.length > 0 ? chunkRes.error : `exit code ${chunkRes.exitCode}`;
        return {
          ok: false,
          exitCode: chunkRes.exitCode,
          output: chunkRes.output,
          stderrOutput: chunkRes.stderrOutput,
          error: `Chunk ${i + 1}/${chunks.length} failed on "${targetPath}": ${errDetail}`,
          hostFingerprint: lastFingerprint
        };
      }
    }

    const verifyCmd = `wc -c < '${safePath}'`;
    const verifyWrapped = RemoteBashTool.wrapCommandWithWorkDir(verifyCmd, workDir);
    const verifyRes = await RemoteBashTool.runSingleSshCommand(cfg, port, verifyWrapped, timeoutSeconds, true);
    if (verifyRes.hostFingerprint.length > 0) {
      lastFingerprint = verifyRes.hostFingerprint;
    }
    const byteCount = (verifyRes.output ?? '').trim();
    const summary = `Wrote ${targetPath} (${chunks.length} chunk(s), total bytes: ${byteCount || 'unknown'})`;
    return {
      ok: verifyRes.ok,
      exitCode: verifyRes.ok ? 0 : verifyRes.exitCode,
      output: summary,
      stderrOutput: verifyRes.stderrOutput,
      error: verifyRes.ok ? '' : (verifyRes.error.length > 0 ? verifyRes.error : 'File byte-count verification failed'),
      hostFingerprint: lastFingerprint
    };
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

    if (action !== 'exec' && action !== 'write_file') {
      return {
        toolCallId: toolCallId,
        toolName: 'remote_bash',
        output: '',
        error: `Unsupported remote_bash action "${action}". Supported actions: "exec", "write_file", "list", "test".`,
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
    const timeoutSeconds = RemoteBashTool.clampTimeoutSeconds(args['timeout_seconds'] as number | undefined, 30);
    const effectivePort = cfg.port > 0 && cfg.port <= 65535 ? cfg.port : 22;

    if (action === 'write_file') {
      const targetPath = typeof args['path'] === 'string' ? (args['path'] as string).trim() : '';
      const fileContent = typeof args['content'] === 'string' ? (args['content'] as string) : '';
      const append = args['append'] === true;
      if (targetPath.length === 0) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: 'Parameter "path" cannot be empty when action="write_file".',
          isError: true
        };
      }
      try {
        const writeRes = await RemoteBashTool.writeFileInChunks(
          cfg,
          effectivePort,
          targetPath,
          fileContent,
          append,
          effectiveWorkDir,
          timeoutSeconds
        );
        const formatted = RemoteBashTool.formatRemoteResult(
          cfg.host.trim(),
          effectivePort,
          writeRes,
          cfg.name,
          cfg.id
        );
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: formatted,
          error: writeRes.ok ? '' : writeRes.error,
          isError: !writeRes.ok
        };
      } catch (err) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: `SSH write_file error on "${cfg.name}": ${err}`,
          isError: true
        };
      }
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

    const heredocParsed = RemoteBashTool.parseHeredocWriteCommand(command);
    if (heredocParsed !== null && (heredocParsed.content.length >= CHUNK_CHAR_LIMIT || RemoteBashTool.hasRiskyShellChars(heredocParsed.content))) {
      try {
        const writeRes = await RemoteBashTool.writeFileInChunks(
          cfg,
          effectivePort,
          heredocParsed.targetPath,
          heredocParsed.content,
          heredocParsed.append,
          effectiveWorkDir,
          timeoutSeconds
        );
        const formatted = RemoteBashTool.formatRemoteResult(
          cfg.host.trim(),
          effectivePort,
          writeRes,
          cfg.name,
          cfg.id
        );
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: formatted,
          error: writeRes.ok ? '' : writeRes.error,
          isError: !writeRes.ok
        };
      } catch (err) {
        return {
          toolCallId: toolCallId,
          toolName: 'remote_bash',
          output: '',
          error: `SSH chunked write error on "${cfg.name}": ${err}`,
          isError: true
        };
      }
    }

    const finalCommand = RemoteBashTool.wrapCommandWithWorkDir(command, effectiveWorkDir);
    const shouldRetryTransient = command.length < LARGE_COMMAND_CHAR_THRESHOLD && !RemoteBashTool.hasRiskyShellChars(command);

    try {
      const sshRes = await RemoteBashTool.runSingleSshCommand(
        cfg,
        effectivePort,
        finalCommand,
        timeoutSeconds,
        shouldRetryTransient
      );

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
