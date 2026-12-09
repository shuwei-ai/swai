/*
 * Persistent configuration store for Swai remote SSH offloading (`remote_bash`).
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import dataPreferences from '@ohos.data.preferences';
import common from '@ohos.app.ability.common';
import { RemoteServerConfig } from './types';

const STORE_NAME = 'swshell_agent_config';
const KEY_REMOTE_ENABLED = 'remote_ssh_enabled';
const KEY_REMOTE_HOST = 'remote_ssh_host';
const KEY_REMOTE_PORT = 'remote_ssh_port';
const KEY_REMOTE_USER = 'remote_ssh_user';
const KEY_REMOTE_PASSWORD = 'remote_ssh_password';
const KEY_REMOTE_KEY_PEM = 'remote_ssh_key_pem';
const KEY_REMOTE_WORKDIR = 'remote_ssh_workdir';
const KEY_REMOTE_FINGERPRINT = 'remote_ssh_fingerprint';

const DEFAULT_REMOTE_CONFIG: RemoteServerConfig = {
  enabled: false,
  host: '',
  port: 22,
  username: '',
  password: '',
  privateKeyPem: '',
  defaultWorkDir: '',
  expectedFingerprint: ''
};

export class AgentConfigStore {
  private static instance: AgentConfigStore = new AgentConfigStore();
  private store: dataPreferences.Preferences | undefined = undefined;

  private remoteConfig: RemoteServerConfig = {
    enabled: DEFAULT_REMOTE_CONFIG.enabled,
    host: DEFAULT_REMOTE_CONFIG.host,
    port: DEFAULT_REMOTE_CONFIG.port,
    username: DEFAULT_REMOTE_CONFIG.username,
    password: DEFAULT_REMOTE_CONFIG.password,
    privateKeyPem: DEFAULT_REMOTE_CONFIG.privateKeyPem,
    defaultWorkDir: DEFAULT_REMOTE_CONFIG.defaultWorkDir,
    expectedFingerprint: DEFAULT_REMOTE_CONFIG.expectedFingerprint
  };

  static getInstance(): AgentConfigStore {
    return AgentConfigStore.instance;
  }

  private async open(context: common.Context): Promise<dataPreferences.Preferences> {
    if (this.store === undefined) {
      this.store = await dataPreferences.getPreferences(context, { name: STORE_NAME });
    }
    return this.store;
  }

  async load(context: common.Context): Promise<RemoteServerConfig> {
    try {
      const store = await this.open(context);
      const rEnabled = (await store.get(KEY_REMOTE_ENABLED, DEFAULT_REMOTE_CONFIG.enabled)) as boolean;
      const rHost = (await store.get(KEY_REMOTE_HOST, DEFAULT_REMOTE_CONFIG.host)) as string;
      const rPort = (await store.get(KEY_REMOTE_PORT, DEFAULT_REMOTE_CONFIG.port)) as number;
      const rUser = (await store.get(KEY_REMOTE_USER, DEFAULT_REMOTE_CONFIG.username)) as string;
      const rPass = (await store.get(KEY_REMOTE_PASSWORD, DEFAULT_REMOTE_CONFIG.password)) as string;
      const rKeyPem = (await store.get(KEY_REMOTE_KEY_PEM, DEFAULT_REMOTE_CONFIG.privateKeyPem)) as string;
      const rWorkDir = (await store.get(KEY_REMOTE_WORKDIR, DEFAULT_REMOTE_CONFIG.defaultWorkDir)) as string;
      const rFingerprint = (await store.get(KEY_REMOTE_FINGERPRINT, DEFAULT_REMOTE_CONFIG.expectedFingerprint)) as string;

      this.remoteConfig = {
        enabled: Boolean(rEnabled),
        host: (rHost ?? '').trim(),
        port: (typeof rPort === 'number' && rPort > 0 && rPort <= 65535) ? rPort : 22,
        username: (rUser ?? '').trim(),
        password: rPass ?? '',
        privateKeyPem: rKeyPem ?? '',
        defaultWorkDir: (rWorkDir ?? '').trim(),
        expectedFingerprint: (rFingerprint ?? '').trim()
      };
    } catch (_err) {
      // Keep default remote config
    }
    return this.remoteConfig;
  }

  getRemoteConfig(): RemoteServerConfig {
    return this.remoteConfig;
  }

  setRemoteConfigMemory(remote: RemoteServerConfig): void {
    this.remoteConfig = remote;
  }

  async saveRemoteConfig(context: common.Context, remote: RemoteServerConfig): Promise<void> {
    this.remoteConfig = remote;
    try {
      const store = await this.open(context);
      await store.put(KEY_REMOTE_ENABLED, remote.enabled);
      await store.put(KEY_REMOTE_HOST, remote.host);
      await store.put(KEY_REMOTE_PORT, remote.port);
      await store.put(KEY_REMOTE_USER, remote.username);
      await store.put(KEY_REMOTE_PASSWORD, remote.password);
      await store.put(KEY_REMOTE_KEY_PEM, remote.privateKeyPem);
      await store.put(KEY_REMOTE_WORKDIR, remote.defaultWorkDir);
      await store.put(KEY_REMOTE_FINGERPRINT, remote.expectedFingerprint);
      await store.flush();
    } catch (_err) {
      // Log or swallow
    }
  }
}
