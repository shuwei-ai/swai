/*
 * Persistent configuration store for Swai multi-host remote SSH offloading (`remote_bash`).
 * Supports managing multiple SSH server profiles, default host routing, selector resolution
 * (by id / name / host:port / user@host / host), and seamless migration from legacy single-host config.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import dataPreferences from '@ohos.data.preferences';
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import { RemoteServerConfig, RemoteServerResolution, RemoteSshStoreState } from './types';

const STORE_NAME = 'swshell_agent_config';
const SERVERS_FILE_NAME = '.remote_ssh_servers_v2.json';

// Legacy v1 single-server preference keys (read-only migration source)
const KEY_REMOTE_ENABLED = 'remote_ssh_enabled';
const KEY_REMOTE_HOST = 'remote_ssh_host';
const KEY_REMOTE_PORT = 'remote_ssh_port';
const KEY_REMOTE_USER = 'remote_ssh_user';
const KEY_REMOTE_PASSWORD = 'remote_ssh_password';
const KEY_REMOTE_KEY_PEM = 'remote_ssh_key_pem';
const KEY_REMOTE_WORKDIR = 'remote_ssh_workdir';
const KEY_REMOTE_FINGERPRINT = 'remote_ssh_fingerprint';

// v2 fallback preference keys (used when filesDir is unavailable)
const KEY_REMOTE_SERVERS_V2 = 'remote_ssh_servers_v2';
const KEY_REMOTE_DEFAULT_ID = 'remote_ssh_default_id';

export const APP_STORAGE_SSH_ENABLED_COUNT = 'remoteSshEnabledCount';
export const APP_STORAGE_SSH_TOTAL_COUNT = 'remoteSshTotalCount';
export const APP_STORAGE_SSH_SUMMARY_TEXT = 'remoteSshSummaryText';

interface PersistedRemoteSshPayload {
  version: number;
  defaultServerId: string;
  servers: RemoteServerConfig[];
}

export interface LegacyRemoteSshFields {
  enabled: boolean;
  host: string;
  port: number;
  username: string;
  password: string;
  privateKeyPem: string;
  defaultWorkDir: string;
  expectedFingerprint: string;
}

let serverIdSequence: number = 0;

export function generateRemoteServerId(): string {
  serverIdSequence += 1;
  const rand = Math.floor(Math.random() * 0xffff).toString(16).padStart(4, '0');
  return `ssh_${Date.now().toString(36)}_${serverIdSequence.toString(36)}_${rand}`;
}

export function createEmptyRemoteServer(id?: string): RemoteServerConfig {
  const effectiveId = id !== undefined && id.trim().length > 0 ? id.trim() : generateRemoteServerId();
  return {
    id: effectiveId,
    name: '',
    description: '',
    enabled: true,
    host: '',
    port: 22,
    username: '',
    password: '',
    privateKeyPem: '',
    defaultWorkDir: '',
    expectedFingerprint: ''
  };
}

export function cloneRemoteServer(src: RemoteServerConfig): RemoteServerConfig {
  return {
    id: src.id,
    name: src.name,
    description: src.description,
    enabled: src.enabled,
    host: src.host,
    port: src.port,
    username: src.username,
    password: src.password,
    privateKeyPem: src.privateKeyPem,
    defaultWorkDir: src.defaultWorkDir,
    expectedFingerprint: src.expectedFingerprint
  };
}

export function sanitizeRemoteServer(input: RemoteServerConfig): RemoteServerConfig {
  const host = (input.host ?? '').trim();
  const port = (typeof input.port === 'number' && !Number.isNaN(input.port) && input.port > 0 && input.port <= 65535)
    ? Math.round(input.port)
    : 22;
  const rawId = (input.id ?? '').trim();
  const id = rawId.length > 0 ? rawId : generateRemoteServerId();
  const rawName = (input.name ?? '').trim();
  const name = rawName.length > 0 ? rawName : (host.length > 0 ? host : 'SSH 服务器');
  return {
    id: id,
    name: name,
    description: (input.description ?? '').trim(),
    enabled: Boolean(input.enabled),
    host: host,
    port: port,
    username: (input.username ?? '').trim(),
    password: input.password ?? '',
    privateKeyPem: input.privateKeyPem ?? '',
    defaultWorkDir: (input.defaultWorkDir ?? '').trim(),
    expectedFingerprint: (input.expectedFingerprint ?? '').trim()
  };
}

export function migrateLegacyRemoteConfig(legacy: LegacyRemoteSshFields): RemoteServerConfig | null {
  const host = (legacy.host ?? '').trim();
  if (host.length === 0) {
    return null;
  }
  const port = (typeof legacy.port === 'number' && legacy.port > 0 && legacy.port <= 65535)
    ? Math.round(legacy.port)
    : 22;
  const isHiSh = host === '127.0.0.1' && port === 2222;
  return sanitizeRemoteServer({
    id: 'migrated_default',
    name: isHiSh ? 'HiSH 本地 Linux' : host,
    description: isHiSh ? '本地 HiSH Linux 环境' : '',
    enabled: Boolean(legacy.enabled),
    host: host,
    port: port,
    username: (legacy.username ?? '').trim(),
    password: legacy.password ?? '',
    privateKeyPem: legacy.privateKeyPem ?? '',
    defaultWorkDir: (legacy.defaultWorkDir ?? '').trim(),
    expectedFingerprint: (legacy.expectedFingerprint ?? '').trim()
  });
}

function readStringField(obj: Record<string, Object>, key: string): string {
  const val = obj[key];
  return typeof val === 'string' ? val : '';
}

function readNumberField(obj: Record<string, Object>, key: string, fallback: number): number {
  const val = obj[key];
  if (typeof val === 'number' && !Number.isNaN(val) && Number.isFinite(val)) {
    return val;
  }
  if (typeof val === 'string') {
    const parsed = parseInt(val.trim(), 10);
    if (!Number.isNaN(parsed)) {
      return parsed;
    }
  }
  return fallback;
}

function readBoolField(obj: Record<string, Object>, key: string, fallback: boolean): boolean {
  const val = obj[key];
  return typeof val === 'boolean' ? val : fallback;
}

export function parseRemoteSshStateJson(rawJson: string): RemoteSshStoreState | null {
  const trimmed = (rawJson ?? '').trim();
  if (trimmed.length === 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(trimmed) as Object;
    let rawList: Object[] = [];
    let defaultId = '';
    if (Array.isArray(parsed)) {
      rawList = parsed as Object[];
    } else if (parsed !== null && typeof parsed === 'object') {
      const obj = parsed as Record<string, Object>;
      defaultId = readStringField(obj, 'defaultServerId').trim();
      const maybeServers = obj['servers'];
      if (Array.isArray(maybeServers)) {
        rawList = maybeServers as Object[];
      }
    } else {
      return null;
    }

    const seenIds: Set<string> = new Set();
    const servers: RemoteServerConfig[] = [];
    for (let i = 0; i < rawList.length; i++) {
      const item = rawList[i];
      if (item === null || typeof item !== 'object') {
        continue;
      }
      const rec = item as Record<string, Object>;
      const sanitized = sanitizeRemoteServer({
        id: readStringField(rec, 'id'),
        name: readStringField(rec, 'name'),
        description: readStringField(rec, 'description'),
        enabled: readBoolField(rec, 'enabled', true),
        host: readStringField(rec, 'host'),
        port: readNumberField(rec, 'port', 22),
        username: readStringField(rec, 'username'),
        password: readStringField(rec, 'password'),
        privateKeyPem: readStringField(rec, 'privateKeyPem'),
        defaultWorkDir: readStringField(rec, 'defaultWorkDir'),
        expectedFingerprint: readStringField(rec, 'expectedFingerprint')
      });
      if (seenIds.has(sanitized.id)) {
        sanitized.id = generateRemoteServerId();
      }
      seenIds.add(sanitized.id);
      servers.push(sanitized);
    }

    return {
      servers: servers,
      defaultServerId: defaultId
    };
  } catch (_err) {
    return null;
  }
}

export function formatRemoteSshSummary(servers: RemoteServerConfig[], defaultServerId: string): string {
  const total = servers.length;
  if (total === 0) {
    return '未配置 · 可添加 HiSH 或远程服务器';
  }
  const enabledList: RemoteServerConfig[] = [];
  for (let i = 0; i < servers.length; i++) {
    if (servers[i].enabled) {
      enabledList.push(servers[i]);
    }
  }
  if (enabledList.length === 0) {
    return `已配置 ${total} 台 · 均未启用`;
  }
  if (enabledList.length === 1) {
    const only = enabledList[0];
    return `${only.name} · ${only.host}:${only.port}`;
  }
  let defName = '';
  for (let i = 0; i < enabledList.length; i++) {
    if (enabledList[i].id === defaultServerId) {
      defName = enabledList[i].name;
      break;
    }
  }
  if (defName.length > 0) {
    return `已启用 ${enabledList.length}/${total} 台 · 默认: ${defName}`;
  }
  return `已启用 ${enabledList.length}/${total} 台`;
}

export class AgentConfigStore {
  private static instance: AgentConfigStore = new AgentConfigStore();
  private store: dataPreferences.Preferences | undefined = undefined;

  private servers: RemoteServerConfig[] = [];
  private defaultServerId: string = '';
  private loaded: boolean = false;

  static getInstance(): AgentConfigStore {
    return AgentConfigStore.instance;
  }

  isLoaded(): boolean {
    return this.loaded;
  }

  private async open(context: common.Context): Promise<dataPreferences.Preferences> {
    if (this.store === undefined) {
      this.store = await dataPreferences.getPreferences(context, { name: STORE_NAME });
    }
    return this.store;
  }

  private getServersFilePath(context: common.Context): string {
    if (!context || !context.filesDir || context.filesDir.length === 0) {
      return '';
    }
    return `${context.filesDir}/${SERVERS_FILE_NAME}`;
  }

  private readStateFromFile(context: common.Context): RemoteSshStoreState | null {
    const filePath = this.getServersFilePath(context);
    if (filePath.length === 0) {
      return null;
    }
    try {
      if (!fs.accessSync(filePath)) {
        return null;
      }
      const raw = fs.readTextSync(filePath);
      return parseRemoteSshStateJson(raw);
    } catch (_err) {
      return null;
    }
  }

  private writeStateToFile(context: common.Context): boolean {
    const filePath = this.getServersFilePath(context);
    if (filePath.length === 0) {
      return false;
    }
    const payload: PersistedRemoteSshPayload = {
      version: 2,
      defaultServerId: this.defaultServerId,
      servers: this.servers
    };
    const serialized = JSON.stringify(payload);
    const tmpPath = `${filePath}.tmp`;
    try {
      const f = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, serialized);
      } finally {
        fs.closeSync(f);
      }
      fs.renameSync(tmpPath, filePath);
      return true;
    } catch (_err) {
      try {
        const f = fs.openSync(filePath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        try {
          fs.writeSync(f.fd, serialized);
        } finally {
          fs.closeSync(f);
        }
        return true;
      } catch (_fallbackErr) {
        return false;
      }
    }
  }

  private reconcileDefaultServerId(): void {
    if (this.servers.length === 0) {
      this.defaultServerId = '';
      return;
    }
    let currentDefault: RemoteServerConfig | null = null;
    let firstEnabled: RemoteServerConfig | null = null;
    for (let i = 0; i < this.servers.length; i++) {
      const s = this.servers[i];
      if (s.id === this.defaultServerId) {
        currentDefault = s;
      }
      if (firstEnabled === null && s.enabled) {
        firstEnabled = s;
      }
    }
    if (currentDefault !== null && (currentDefault.enabled || firstEnabled === null)) {
      return;
    }
    if (firstEnabled !== null) {
      this.defaultServerId = firstEnabled.id;
    } else {
      this.defaultServerId = this.servers[0].id;
    }
  }

  private syncAppStorageSummary(): void {
    let enabledCount = 0;
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].enabled) {
        enabledCount += 1;
      }
    }
    const summaryText = formatRemoteSshSummary(this.servers, this.defaultServerId);
    try {
      AppStorage.setOrCreate<number>(APP_STORAGE_SSH_ENABLED_COUNT, enabledCount);
      AppStorage.setOrCreate<number>(APP_STORAGE_SSH_TOTAL_COUNT, this.servers.length);
      AppStorage.setOrCreate<string>(APP_STORAGE_SSH_SUMMARY_TEXT, summaryText);
    } catch (_err) {
      // Safe no-op in headless unit test environments without ArkUI runtime
    }
  }

  private async persistState(context: common.Context): Promise<void> {
    const wroteFile = this.writeStateToFile(context);
    try {
      const store = await this.open(context);
      await store.put(KEY_REMOTE_DEFAULT_ID, this.defaultServerId);
      if (!wroteFile) {
        const payload: PersistedRemoteSshPayload = {
          version: 2,
          defaultServerId: this.defaultServerId,
          servers: this.servers
        };
        await store.put(KEY_REMOTE_SERVERS_V2, JSON.stringify(payload));
      }
      await store.flush();
    } catch (_err) {
      // File persistence already attempted; swallow preference flush errors
    }
  }

  async load(context: common.Context): Promise<RemoteSshStoreState> {
    try {
      // 1. Primary v2 file store (no 8KB preference value cap for multi-key PEMs)
      const fileState = this.readStateFromFile(context);
      if (fileState !== null) {
        this.servers = fileState.servers;
        this.defaultServerId = fileState.defaultServerId;
        this.reconcileDefaultServerId();
        this.loaded = true;
        this.syncAppStorageSummary();
        return this.getStoreState();
      }

      // 2. Fallback v2 preference key
      const store = await this.open(context);
      const prefV2 = (await store.get(KEY_REMOTE_SERVERS_V2, '')) as string;
      const prefState = parseRemoteSshStateJson(prefV2);
      if (prefState !== null) {
        this.servers = prefState.servers;
        const prefDefault = (await store.get(KEY_REMOTE_DEFAULT_ID, '')) as string;
        this.defaultServerId = prefState.defaultServerId.length > 0 ? prefState.defaultServerId : (prefDefault ?? '').trim();
        this.reconcileDefaultServerId();
        this.writeStateToFile(context);
        this.loaded = true;
        this.syncAppStorageSummary();
        return this.getStoreState();
      }

      // 3. Migrate legacy v1 single-server keys seamlessly
      const rEnabled = (await store.get(KEY_REMOTE_ENABLED, false)) as boolean;
      const rHost = (await store.get(KEY_REMOTE_HOST, '')) as string;
      const rPort = (await store.get(KEY_REMOTE_PORT, 22)) as number;
      const rUser = (await store.get(KEY_REMOTE_USER, '')) as string;
      const rPass = (await store.get(KEY_REMOTE_PASSWORD, '')) as string;
      const rKeyPem = (await store.get(KEY_REMOTE_KEY_PEM, '')) as string;
      const rWorkDir = (await store.get(KEY_REMOTE_WORKDIR, '')) as string;
      const rFingerprint = (await store.get(KEY_REMOTE_FINGERPRINT, '')) as string;

      const migrated = migrateLegacyRemoteConfig({
        enabled: Boolean(rEnabled),
        host: rHost ?? '',
        port: rPort,
        username: rUser ?? '',
        password: rPass ?? '',
        privateKeyPem: rKeyPem ?? '',
        defaultWorkDir: rWorkDir ?? '',
        expectedFingerprint: rFingerprint ?? ''
      });
      if (migrated !== null) {
        this.servers = [migrated];
        this.defaultServerId = migrated.id;
        await this.persistState(context);
      } else {
        this.servers = [];
        this.defaultServerId = '';
      }
      this.loaded = true;
    } catch (_err) {
      // Keep current in-memory state on IO error
    }
    this.syncAppStorageSummary();
    return this.getStoreState();
  }

  async ensureLoaded(context: common.Context): Promise<RemoteSshStoreState> {
    if (this.loaded) {
      this.syncAppStorageSummary();
      return this.getStoreState();
    }
    return await this.load(context);
  }

  getStoreState(): RemoteSshStoreState {
    return {
      servers: this.getRemoteServers(),
      defaultServerId: this.defaultServerId
    };
  }

  getRemoteServers(): RemoteServerConfig[] {
    const out: RemoteServerConfig[] = [];
    for (let i = 0; i < this.servers.length; i++) {
      out.push(cloneRemoteServer(this.servers[i]));
    }
    return out;
  }

  getEnabledRemoteServers(): RemoteServerConfig[] {
    const out: RemoteServerConfig[] = [];
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].enabled) {
        out.push(cloneRemoteServer(this.servers[i]));
      }
    }
    return out;
  }

  getDefaultServerId(): string {
    return this.defaultServerId;
  }

  getRemoteServerById(id: string): RemoteServerConfig | null {
    const target = (id ?? '').trim();
    if (target.length === 0) {
      return null;
    }
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].id === target) {
        return cloneRemoteServer(this.servers[i]);
      }
    }
    return null;
  }

  getSummaryText(): string {
    return formatRemoteSshSummary(this.servers, this.defaultServerId);
  }

  setRemoteServersMemory(servers: RemoteServerConfig[], defaultServerId?: string): void {
    const next: RemoteServerConfig[] = [];
    const seenIds: Set<string> = new Set();
    for (let i = 0; i < servers.length; i++) {
      const sanitized = sanitizeRemoteServer(servers[i]);
      if (seenIds.has(sanitized.id)) {
        sanitized.id = generateRemoteServerId();
      }
      seenIds.add(sanitized.id);
      next.push(sanitized);
    }
    this.servers = next;
    this.defaultServerId = defaultServerId !== undefined ? defaultServerId.trim() : this.defaultServerId;
    this.reconcileDefaultServerId();
    this.loaded = true;
    this.syncAppStorageSummary();
  }

  upsertRemoteServerMemory(server: RemoteServerConfig, makeDefault?: boolean): RemoteServerConfig {
    const sanitized = sanitizeRemoteServer(server);
    let updated = false;
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].id === sanitized.id) {
        this.servers[i] = sanitized;
        updated = true;
        break;
      }
    }
    if (!updated) {
      this.servers.push(sanitized);
    }
    if (makeDefault === true || this.defaultServerId.length === 0) {
      this.defaultServerId = sanitized.id;
    }
    this.reconcileDefaultServerId();
    this.loaded = true;
    this.syncAppStorageSummary();
    return cloneRemoteServer(sanitized);
  }

  deleteRemoteServerMemory(id: string): boolean {
    const target = (id ?? '').trim();
    const before = this.servers.length;
    const next: RemoteServerConfig[] = [];
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].id !== target) {
        next.push(this.servers[i]);
      }
    }
    if (next.length === before) {
      return false;
    }
    this.servers = next;
    if (this.defaultServerId === target) {
      this.defaultServerId = '';
    }
    this.reconcileDefaultServerId();
    this.syncAppStorageSummary();
    return true;
  }

  setDefaultServerMemory(id: string): boolean {
    const target = (id ?? '').trim();
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].id === target) {
        this.defaultServerId = target;
        this.syncAppStorageSummary();
        return true;
      }
    }
    return false;
  }

  setServerEnabledMemory(id: string, enabled: boolean): boolean {
    const target = (id ?? '').trim();
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].id === target) {
        this.servers[i].enabled = enabled;
        this.reconcileDefaultServerId();
        this.syncAppStorageSummary();
        return true;
      }
    }
    return false;
  }

  async upsertRemoteServer(
    context: common.Context,
    server: RemoteServerConfig,
    makeDefault?: boolean
  ): Promise<RemoteServerConfig> {
    const saved = this.upsertRemoteServerMemory(server, makeDefault);
    await this.persistState(context);
    return saved;
  }

  async deleteRemoteServer(context: common.Context, id: string): Promise<boolean> {
    const removed = this.deleteRemoteServerMemory(id);
    if (removed) {
      await this.persistState(context);
    }
    return removed;
  }

  async setDefaultServer(context: common.Context, id: string): Promise<boolean> {
    const ok = this.setDefaultServerMemory(id);
    if (ok) {
      await this.persistState(context);
    }
    return ok;
  }

  async setServerEnabled(context: common.Context, id: string, enabled: boolean): Promise<boolean> {
    const ok = this.setServerEnabledMemory(id, enabled);
    if (ok) {
      await this.persistState(context);
    }
    return ok;
  }

  formatAvailableServersHint(includeDisabled?: boolean): string {
    const list = includeDisabled === true ? this.servers : this.getEnabledRemoteServers();
    if (list.length === 0) {
      return 'No enabled SSH servers available. Ask the user to add or enable one in 设置 -> 本地 Linux / SSH.';
    }
    const items: string[] = [];
    for (let i = 0; i < list.length; i++) {
      const s = list[i];
      const defTag = s.id === this.defaultServerId ? ' [default]' : '';
      const stateTag = s.enabled ? '' : ' [disabled]';
      items.push(`"${s.name}" (id: ${s.id}, ${s.username}@${s.host}:${s.port})${defTag}${stateTag}`);
    }
    return `Available SSH servers: ${items.join('; ')}.`;
  }

  private finalizeSelectorMatches(
    rawSelector: string,
    matches: RemoteServerConfig[],
    includeDisabled: boolean
  ): RemoteServerResolution {
    if (matches.length === 1) {
      const m = matches[0];
      if (!includeDisabled && !m.enabled) {
        return {
          server: null,
          error: `SSH server "${m.name}" (id: ${m.id}, ${m.host}:${m.port}) is currently disabled. ${this.formatAvailableServersHint(false)}`
        };
      }
      return {
        server: cloneRemoteServer(m),
        error: ''
      };
    }

    // Multiple matches: if not including disabled, see if only one enabled server matches
    if (!includeDisabled) {
      const enabledMatches: RemoteServerConfig[] = [];
      for (let i = 0; i < matches.length; i++) {
        if (matches[i].enabled) {
          enabledMatches.push(matches[i]);
        }
      }
      if (enabledMatches.length === 1) {
        return {
          server: cloneRemoteServer(enabledMatches[0]),
          error: ''
        };
      }
      if (enabledMatches.length === 0) {
        return {
          server: null,
          error: `All SSH servers matching "${rawSelector}" are disabled. ${this.formatAvailableServersHint(false)}`
        };
      }
      matches = enabledMatches;
    }

    const desc: string[] = [];
    const clonedMatches: RemoteServerConfig[] = [];
    for (let i = 0; i < matches.length; i++) {
      const s = matches[i];
      clonedMatches.push(cloneRemoteServer(s));
      desc.push(`"${s.name}" (id: ${s.id}, ${s.username}@${s.host}:${s.port})`);
    }
    return {
      server: null,
      error: `Ambiguous SSH server selector "${rawSelector}" matched ${matches.length} servers: ${desc.join('; ')}. Please specify the exact id or name.`,
      ambiguousMatches: clonedMatches
    };
  }

  resolveRemoteServer(selector?: string, includeDisabled?: boolean): RemoteServerResolution {
    const allowDisabled = includeDisabled === true;
    const rawSel = (selector ?? '').trim();

    if (rawSel.length > 0) {
      const lowerSel = rawSel.toLowerCase();

      // Priority 1: exact id match
      for (let i = 0; i < this.servers.length; i++) {
        if (this.servers[i].id === rawSel) {
          return this.finalizeSelectorMatches(rawSel, [this.servers[i]], allowDisabled);
        }
      }

      // Priority 2: case-insensitive name match
      const byName: RemoteServerConfig[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        if (this.servers[i].name.trim().toLowerCase() === lowerSel) {
          byName.push(this.servers[i]);
        }
      }
      if (byName.length > 0) {
        return this.finalizeSelectorMatches(rawSel, byName, allowDisabled);
      }

      // Priority 3: user@host:port or user@host match
      const byUserHost: RemoteServerConfig[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        const s = this.servers[i];
        const uhp = `${s.username}@${s.host}:${s.port}`.toLowerCase();
        const uh = `${s.username}@${s.host}`.toLowerCase();
        if (uhp === lowerSel || uh === lowerSel) {
          byUserHost.push(s);
        }
      }
      if (byUserHost.length > 0) {
        return this.finalizeSelectorMatches(rawSel, byUserHost, allowDisabled);
      }

      // Priority 4: host:port match
      const byHostPort: RemoteServerConfig[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        const s = this.servers[i];
        if (`${s.host}:${s.port}`.toLowerCase() === lowerSel) {
          byHostPort.push(s);
        }
      }
      if (byHostPort.length > 0) {
        return this.finalizeSelectorMatches(rawSel, byHostPort, allowDisabled);
      }

      // Priority 5: host match
      const byHost: RemoteServerConfig[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        if (this.servers[i].host.trim().toLowerCase() === lowerSel) {
          byHost.push(this.servers[i]);
        }
      }
      if (byHost.length > 0) {
        return this.finalizeSelectorMatches(rawSel, byHost, allowDisabled);
      }

      return {
        server: null,
        error: `SSH server "${rawSel}" not found. ${this.formatAvailableServersHint(allowDisabled)}`
      };
    }

    // No selector: use default enabled server, or sole enabled server
    if (this.servers.length === 0) {
      return {
        server: null,
        error: 'No remote SSH servers configured. Ask the user to add one in 设置 -> 本地 Linux / SSH.'
      };
    }

    const enabledList = this.getEnabledRemoteServers();
    if (enabledList.length === 0) {
      if (allowDisabled) {
        const def = this.getRemoteServerById(this.defaultServerId);
        return {
          server: def !== null ? def : cloneRemoteServer(this.servers[0]),
          error: ''
        };
      }
      return {
        server: null,
        error: `All ${this.servers.length} configured remote SSH server(s) are disabled. Ask the user to enable one in 设置 -> 本地 Linux / SSH.`
      };
    }

    if (this.defaultServerId.length > 0) {
      for (let i = 0; i < enabledList.length; i++) {
        if (enabledList[i].id === this.defaultServerId) {
          return {
            server: enabledList[i],
            error: ''
          };
        }
      }
    }

    if (enabledList.length === 1) {
      return {
        server: enabledList[0],
        error: ''
      };
    }

    return {
      server: null,
      error: `Multiple remote SSH servers are enabled and no default is selected. Specify the "server" parameter (id, name, or host:port). ${this.formatAvailableServersHint(false)}`,
      ambiguousMatches: enabledList
    };
  }

  // --- Backward-compatible single-server wrappers ---

  getRemoteConfig(): RemoteServerConfig {
    const resolved = this.resolveRemoteServer(undefined, false);
    if (resolved.server !== null) {
      return resolved.server;
    }
    if (this.servers.length > 0) {
      return cloneRemoteServer(this.servers[0]);
    }
    const empty = createEmptyRemoteServer('default');
    empty.enabled = false;
    return empty;
  }

  setRemoteConfigMemory(remote: RemoteServerConfig): void {
    const sanitized = sanitizeRemoteServer(remote);
    this.servers = [sanitized];
    this.defaultServerId = sanitized.id;
    this.loaded = true;
    this.syncAppStorageSummary();
  }

  async saveRemoteConfig(context: common.Context, remote: RemoteServerConfig): Promise<void> {
    await this.upsertRemoteServer(context, remote, true);
  }
}
