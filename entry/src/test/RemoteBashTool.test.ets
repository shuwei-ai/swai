/*
 * Unit tests for multi-host SSH configuration (`AgentConfigStore`) and `RemoteBashTool`.
 * Covers v1->v2 migration, CRUD & default reconciliation, selector resolution, credential redaction,
 * `action="list"|"test"|"exec"`, concurrent multi-host dispatch, and ToolRegistry integration.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import {
  AgentConfigStore,
  formatRemoteSshSummary,
  migrateLegacyRemoteConfig,
  parseRemoteSshStateJson
} from '../main/ets/agent/AgentConfigStore';
import { RemoteBashTool } from '../main/ets/agent/tools/RemoteBashTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';
import { RemoteServerConfig } from '../main/ets/agent/types';
import { SshExecNativeRequest, SshExecNativeResult } from '../main/ets/common/NativeBridge';

function makeServer(
  id: string,
  name: string,
  host: string,
  port: number,
  username: string,
  password: string,
  enabled: boolean,
  defaultWorkDir: string = '/root',
  description: string = '',
  privateKeyPem: string = ''
): RemoteServerConfig {
  return {
    id: id,
    name: name,
    description: description,
    enabled: enabled,
    host: host,
    port: port,
    username: username,
    password: password,
    privateKeyPem: privateKeyPem,
    defaultWorkDir: defaultWorkDir,
    expectedFingerprint: ''
  };
}

export default function remoteBashToolTest() {
  describe('RemoteBashToolTest', () => {

    it('RemoteBashTool_definition_supports_multi_host_parameters', 0, () => {
      const def = RemoteBashTool.getDefinition();
      expect(def.function.name).assertEqual('remote_bash');
      expect(def.function.parameters.properties['action'] !== undefined).assertTrue();
      expect(def.function.parameters.properties['server'] !== undefined).assertTrue();
      expect(def.function.parameters.properties['command'] !== undefined).assertTrue();
      expect(def.function.parameters.properties['work_dir'] !== undefined).assertTrue();
      expect(def.function.parameters.properties['timeout_seconds'] !== undefined).assertTrue();
      const req = def.function.parameters.required ?? [];
      expect(req.length).assertEqual(0);
    });

    it('AgentConfigStore_migrates_legacy_single_host_config', 0, () => {
      const hish = migrateLegacyRemoteConfig({
        enabled: true,
        host: '127.0.0.1',
        port: 2222,
        username: 'root',
        password: 'secret',
        privateKeyPem: '',
        defaultWorkDir: '/root',
        expectedFingerprint: ''
      });
      expect(hish !== null).assertTrue();
      if (hish !== null) {
        expect(hish.name).assertEqual('HiSH 本地 Linux');
        expect(hish.port).assertEqual(2222);
        expect(hish.enabled).assertTrue();
      }

      const empty = migrateLegacyRemoteConfig({
        enabled: false,
        host: '   ',
        port: 22,
        username: '',
        password: '',
        privateKeyPem: '',
        defaultWorkDir: '',
        expectedFingerprint: ''
      });
      expect(empty === null).assertTrue();
    });

    it('AgentConfigStore_parses_v2_json_and_deduplicates_ids', 0, () => {
      const raw = '{"version":2,"defaultServerId":"srv-b","servers":[' +
        '{"id":"dup","name":"Node A","host":"10.0.0.1","port":22,"username":"ops","password":"p1","enabled":true},' +
        '{"id":"dup","name":"Node B","host":"10.0.0.2","port":2222,"username":"dev","password":"p2","enabled":true}' +
        ']}';
      const parsed = parseRemoteSshStateJson(raw);
      expect(parsed !== null).assertTrue();
      if (parsed !== null) {
        expect(parsed.servers.length).assertEqual(2);
        expect(parsed.servers[0].id === parsed.servers[1].id).assertFalse();
        expect(parsed.servers[1].port).assertEqual(2222);
      }
      expect(parseRemoteSshStateJson('{broken json') === null).assertTrue();
    });

    it('AgentConfigStore_crud_default_reconciliation_and_summary', 0, () => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([], '');
      expect(formatRemoteSshSummary(store.getRemoteServers(), store.getDefaultServerId())).assertContain('未配置');

      const s1 = makeServer('srv_hish', 'HiSH', '127.0.0.1', 2222, 'root', 'pw1', true);
      const s2 = makeServer('srv_gpu', 'GPU-L20', '10.0.0.8', 22, 'ubuntu', 'pw2', true, '/workspace', 'L20 Training');
      store.upsertRemoteServerMemory(s1, true);
      store.upsertRemoteServerMemory(s2, false);

      expect(store.getRemoteServers().length).assertEqual(2);
      expect(store.getDefaultServerId()).assertEqual('srv_hish');
      expect(store.getSummaryText()).assertContain('2/2');
      expect(store.getSummaryText()).assertContain('HiSH');

      // Disabling current default promotes remaining enabled server
      store.setServerEnabledMemory('srv_hish', false);
      expect(store.getDefaultServerId()).assertEqual('srv_gpu');

      // Deleting remaining server leaves only disabled srv_hish
      const removed = store.deleteRemoteServerMemory('srv_gpu');
      expect(removed).assertTrue();
      expect(store.getRemoteServers().length).assertEqual(1);
      expect(store.getDefaultServerId()).assertEqual('srv_hish');

      store.setRemoteServersMemory([], '');
    });

    it('AgentConfigStore_resolves_selectors_and_detects_ambiguity', 0, () => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_a', 'Prod-Web', '192.168.1.50', 22, 'root', 'pwA', true),
        makeServer('srv_b', 'Prod-Worker', '192.168.1.50', 2222, 'deploy', 'pwB', true),
        makeServer('srv_c', 'Offline-Box', '10.0.0.9', 22, 'admin', 'pwC', false)
      ], 'srv_a');

      expect(store.resolveRemoteServer('srv_b').server?.id).assertEqual('srv_b');
      expect(store.resolveRemoteServer('prod-worker').server?.id).assertEqual('srv_b');
      expect(store.resolveRemoteServer('deploy@192.168.1.50:2222').server?.id).assertEqual('srv_b');
      expect(store.resolveRemoteServer('192.168.1.50:22').server?.id).assertEqual('srv_a');
      expect(store.resolveRemoteServer(undefined).server?.id).assertEqual('srv_a');

      // Same host across two enabled servers is ambiguous
      const amb = store.resolveRemoteServer('192.168.1.50');
      expect(amb.server === null).assertTrue();
      expect(amb.error).assertContain('Ambiguous');

      // Disabled server rejected for exec
      const disabledRes = store.resolveRemoteServer('Offline-Box', false);
      expect(disabledRes.server === null).assertTrue();
      expect(disabledRes.error).assertContain('disabled');

      // Unknown server includes hint
      const missingRes = store.resolveRemoteServer('nonexistent');
      expect(missingRes.server === null).assertTrue();
      expect(missingRes.error).assertContain('Available SSH servers');

      store.setRemoteServersMemory([], '');
    });

    it('RemoteBashTool_list_action_redacts_secrets', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer(
          'srv_hish',
          'HiSH',
          '127.0.0.1',
          2222,
          'root',
          'TOP_SECRET_PASSWORD_999',
          true,
          '/root',
          'Local Linux',
          '-----BEGIN RSA PRIVATE KEY-----\nSECRET_KEY_BODY\n-----END RSA PRIVATE KEY-----'
        ),
        makeServer('srv_gpu', 'GPU-L20', '10.1.2.3', 22, 'ubuntu', 'ANOTHER_SECRET_888', false, '/data')
      ], 'srv_hish');

      const res = await RemoteBashTool.execute('call-list', { 'action': 'list' });
      expect(res.isError).assertFalse();
      expect(res.output).assertContain('srv_hish');
      expect(res.output).assertContain('GPU-L20');
      expect(res.output).assertContain('password+key');
      expect(res.output.includes('TOP_SECRET_PASSWORD_999')).assertFalse();
      expect(res.output.includes('SECRET_KEY_BODY')).assertFalse();
      expect(res.output.includes('ANOTHER_SECRET_888')).assertFalse();

      store.setRemoteServersMemory([], '');
      done();
    });

    it('RemoteBashTool_executes_concurrently_on_multiple_targets', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_hish', 'HiSH', '127.0.0.1', 2222, 'root', 'pw1', true, '/root'),
        makeServer('srv_gpu', 'GPU-L20', '10.20.30.40', 2200, 'ubuntu', 'pw2', true, '/srv/work')
      ], 'srv_hish');

      const capturedRequests: SshExecNativeRequest[] = [];
      RemoteBashTool.setCustomRunner(async (req: SshExecNativeRequest): Promise<SshExecNativeResult> => {
        capturedRequests.push(req);
        return {
          ok: true,
          exitCode: 0,
          output: `ran on ${req.host}:${req.port} as ${req.username} -> ${req.command}`,
          stderrOutput: '',
          error: '',
          hostFingerprint: 'SHA256:mockfp'
        };
      });

      const results = await Promise.all([
        RemoteBashTool.execute('call-default', { 'command': 'hostname' }),
        RemoteBashTool.execute('call-gpu', { 'server': 'GPU-L20', 'command': 'nvidia-smi' })
      ]);

      expect(results[0].isError).assertFalse();
      expect(results[0].output).assertContain('127.0.0.1:2222');
      expect(results[0].output).assertContain('SSH HiSH (127.0.0.1:2222) | id: srv_hish');

      expect(results[1].isError).assertFalse();
      expect(results[1].output).assertContain('10.20.30.40:2200');
      expect(results[1].output).assertContain("cd '/srv/work' && (nvidia-smi)");
      expect(results[1].output).assertContain('SSH GPU-L20 (10.20.30.40:2200) | id: srv_gpu');
      expect(capturedRequests.length).assertEqual(2);

      RemoteBashTool.setCustomRunner(null);
      store.setRemoteServersMemory([], '');
      done();
    });

    it('RemoteBashTool_test_action_probes_all_enabled_hosts_and_works_via_registry', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_ok', 'Node-OK', '10.0.0.1', 22, 'root', 'pw1', true),
        makeServer('srv_bad', 'Node-Down', '10.0.0.2', 22, 'root', 'pw2', true)
      ], 'srv_ok');

      RemoteBashTool.setCustomRunner(async (req: SshExecNativeRequest): Promise<SshExecNativeResult> => {
        if (req.host === '10.0.0.1') {
          return {
            ok: true,
            exitCode: 0,
            output: 'Linux node-ok 6.8.0\n/root\nuid=0',
            stderrOutput: '',
            error: '',
            hostFingerprint: 'SHA256:ok'
          };
        }
        return {
          ok: false,
          exitCode: -1,
          output: '',
          stderrOutput: '',
          error: 'Connection refused',
          hostFingerprint: ''
        };
      });

      const res = await ToolRegistry.executeRaw({
        id: 'call-test-all',
        type: 'function',
        function: {
          name: 'remote_bash',
          arguments: '{"action":"test"}'
        }
      });

      expect(res.isError).assertFalse();
      expect(res.output).assertContain('1/2 reachable');
      expect(res.output).assertContain('[OK] Node-OK');
      expect(res.output).assertContain('[FAIL] Node-Down');
      expect(res.output).assertContain('Connection refused');

      RemoteBashTool.setCustomRunner(null);
      store.setRemoteServersMemory([], '');
      done();
    });

    it('RemoteBashTool_write_file_action_chunks_base64_and_verifies_bytes', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_hish', 'HiSH', '127.0.0.1', 2222, 'root', 'pw1', true, '/opt/GemBridge')
      ], 'srv_hish');

      const longSpecialContent = [
        '# Deploy README',
        '```text',
        '┌──────────────┐  $HOME / `backtick` / \\slash\\',
        '│ 中文测试段落 │',
        '└──────────────┘',
        '```',
        'A'.repeat(2400)
      ].join('\n');

      const commands: string[] = [];
      RemoteBashTool.setCustomRunner(async (req: SshExecNativeRequest): Promise<SshExecNativeResult> => {
        commands.push(req.command);
        if (req.command.indexOf('wc -c') >= 0) {
          return {
            ok: true,
            exitCode: 0,
            output: '2518',
            stderrOutput: '',
            error: '',
            hostFingerprint: 'SHA256:chunkfp'
          };
        }
        return {
          ok: true,
          exitCode: 0,
          output: '',
          stderrOutput: '',
          error: '',
          hostFingerprint: 'SHA256:chunkfp'
        };
      });

      const res = await RemoteBashTool.execute('call-write-file', {
        'action': 'write_file',
        'path': 'deploy/README.md',
        'content': longSpecialContent
      });

      expect(res.isError).assertFalse();
      expect(res.output).assertContain('Wrote deploy/README.md');
      expect(res.output).assertContain('total bytes: 2518');

      let base64ChunkCmds = 0;
      for (let i = 0; i < commands.length; i++) {
        if (commands[i].indexOf('| base64 -d >>') >= 0) {
          base64ChunkCmds += 1;
          expect(commands[i].indexOf(longSpecialContent) < 0).assertTrue();
        }
      }
      expect(base64ChunkCmds >= 2).assertTrue();
      expect(commands[0].indexOf('mkdir -p') >= 0).assertTrue();
      expect(commands[commands.length - 1].indexOf('wc -c') >= 0).assertTrue();

      RemoteBashTool.setCustomRunner(null);
      store.setRemoteServersMemory([], '');
      done();
    });

    it('RemoteBashTool_exec_auto_chunks_heredoc_with_special_chars', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_hish', 'HiSH', '127.0.0.1', 2222, 'root', 'pw1', true, '/opt/GemBridge')
      ], 'srv_hish');

      const heredocCmd = [
        "cat <<'EOF' > deploy/README.md",
        '# Title with `backtick` and $VAR',
        '┌──────┐',
        '│ 节点 │',
        '└──────┘',
        'EOF'
      ].join('\n');

      const commands: string[] = [];
      RemoteBashTool.setCustomRunner(async (req: SshExecNativeRequest): Promise<SshExecNativeResult> => {
        commands.push(req.command);
        return {
          ok: true,
          exitCode: 0,
          output: req.command.indexOf('wc -c') >= 0 ? '74' : '',
          stderrOutput: '',
          error: '',
          hostFingerprint: 'SHA256:hdok'
        };
      });

      const res = await RemoteBashTool.execute('call-heredoc', {
        'command': heredocCmd
      });

      expect(res.isError).assertFalse();
      expect(res.output).assertContain('Wrote deploy/README.md');
      expect(commands.some((c: string) => c.indexOf('base64 -d >>') >= 0)).assertTrue();
      expect(commands.some((c: string) => c.indexOf("cat <<'EOF'") >= 0)).assertFalse();

      RemoteBashTool.setCustomRunner(null);
      store.setRemoteServersMemory([], '');
      done();
    });

    it('RemoteBashTool_retries_transient_disconnect_on_short_safe_command', 0, async (done: () => void) => {
      const store = AgentConfigStore.getInstance();
      store.setRemoteServersMemory([
        makeServer('srv_hish', 'HiSH', '127.0.0.1', 2222, 'root', 'pw1', true, '/root')
      ], 'srv_hish');

      let attempts = 0;
      RemoteBashTool.setCustomRunner(async (_req: SshExecNativeRequest): Promise<SshExecNativeResult> => {
        attempts += 1;
        if (attempts === 1) {
          return {
            ok: false,
            exitCode: -1,
            output: '',
            stderrOutput: '',
            error: 'Remote host closed SSH connection unexpectedly',
            hostFingerprint: ''
          };
        }
        return {
          ok: true,
          exitCode: 0,
          output: 'recovered-ok',
          stderrOutput: '',
          error: '',
          hostFingerprint: 'SHA256:rec'
        };
      });

      const res = await RemoteBashTool.execute('call-retry', {
        'command': 'pwd'
      });

      expect(attempts).assertEqual(2);
      expect(res.isError).assertFalse();
      expect(res.output).assertContain('recovered-ok');

      RemoteBashTool.setCustomRunner(null);
      store.setRemoteServersMemory([], '');
      done();
    });
  });
}
