/**
 * Swai (Shuwei AI) <-> DeepSeek Harness (DSH) Engine Manager
 *
 * Manages the in-process DeepSeek Harness Node.js runtime on HarmonyOS NEXT:
 * - Starts/stops Native C ABI host (dsh_host_swai_v1) and DshToolBridge
 * - Tracks engine readiness, loopback URL/port, and active bridged tool state
 * - Synchronizes runtime status to AppStorage and UI state listeners
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import {
  dshHostStartNative,
  dshHostStopNative,
  dshHostGetSnapshotNative,
  DshHostSnapshot
} from '../../common/NativeBridge';
import { DshToolBridge } from './DshToolBridge';
import hilog from '@ohos.hilog';
import fs from '@ohos.file.fs';

const DOMAIN = 0x3F00;
const TAG = 'DshAgentManager';

export interface DshUiState {
  phase: string;
  isConnected: boolean;
  port: number;
  baseUrl: string;
  authToken?: string;
  activeTool?: string;
  activeAction?: string;
  lastError?: string;
}

export type DshUiStateListener = (state: DshUiState) => void;

export class DshAgentManager {
  private static instance: DshAgentManager | null = null;
  private stateListeners: DshUiStateListener[] = [];
  private workspaceRoot: string = '';
  private startEnginePromise: Promise<boolean> | null = null;
  private engineStartEpochMs: number = 0;
  private currentState: DshUiState = {
    phase: 'idle',
    isConnected: false,
    port: 0,
    baseUrl: ''
  };

  static getInstance(): DshAgentManager {
    if (!DshAgentManager.instance) {
      DshAgentManager.instance = new DshAgentManager();
    }
    return DshAgentManager.instance;
  }

  constructor() {
    // Listen to native tool bridge events
    DshToolBridge.getInstance().addListener((tool, action, status) => {
      if (status === 'started') {
        this.updateState({ activeTool: tool, activeAction: action });
      } else {
        this.updateState({ activeTool: undefined, activeAction: undefined });
      }
    });
  }

  getState(): DshUiState {
    if (!this.currentState.authToken || this.currentState.port === 0 || this.currentState.port === 2026) {
      try {
        const snap = dshHostGetSnapshotNative();
        if (snap && snap.phase === 'running' && snap.port > 0) {
          this.currentState.phase = 'running';
          this.currentState.isConnected = true;
          this.currentState.port = snap.port;
          this.currentState.baseUrl = snap.baseUrl;
          this.currentState.authToken = snap.token;
        }
      } catch (_e) {
        // ignore
      }
    }
    return this.currentState;
  }

  getAuthenticatedUrl(workspaceRoot?: string): string {
    const state = this.getState();
    if (state.baseUrl && state.port > 0) {
      return `${state.baseUrl}/`;
    }
    // Fallback: Check ready.json on disk directly
    try {
      const candidates: string[] = [];
      const ws = workspaceRoot || this.workspaceRoot;
      if (ws && ws.length > 0) {
        candidates.push(`${ws}/ready.json`);
      }
      candidates.push('/data/storage/el2/base/haps/entry/files/workspace/ready.json');
      for (let i = 0; i < candidates.length; i++) {
        const p = candidates[i];
        if (fs.accessSync(p)) {
          const content = fs.readTextSync(p);
          const obj = JSON.parse(content) as Record<string, Object>;
          if (obj) {
            if (typeof obj.baseUrl === 'string' && (obj.baseUrl as string).length > 0) {
              return `${obj.baseUrl as string}/`;
            }
            if (typeof obj.url === 'string' && (obj.url as string).length > 0) {
              return obj.url as string;
            }
          }
        }
      }
    } catch (_e) {
      // ignore
    }
    return state.baseUrl || '';
  }

  addUiStateListener(listener: DshUiStateListener): void {
    this.stateListeners.push(listener);
    listener(this.currentState);
  }

  removeUiStateListener(listener: DshUiStateListener): void {
    this.stateListeners = this.stateListeners.filter(l => l !== listener);
  }

  getCurrentState(): DshUiState {
    return this.currentState;
  }

  getSnapshot(): DshHostSnapshot {
    return dshHostGetSnapshotNative();
  }

  isEngineRunning(): boolean {
    return this.currentState.phase === 'running' && this.currentState.isConnected;
  }

  private updateState(partial: Partial<DshUiState>): void {
    if (partial.phase !== undefined) {
      this.currentState.phase = partial.phase;
    }
    if (partial.isConnected !== undefined) {
      this.currentState.isConnected = partial.isConnected;
    }
    if (partial.port !== undefined) {
      this.currentState.port = partial.port;
    }
    if (partial.baseUrl !== undefined) {
      this.currentState.baseUrl = partial.baseUrl;
    }
    if (partial.authToken !== undefined) {
      this.currentState.authToken = partial.authToken;
    }
    if (partial.activeTool !== undefined) {
      this.currentState.activeTool = partial.activeTool;
    }
    if (partial.activeAction !== undefined) {
      this.currentState.activeAction = partial.activeAction;
    }
    if (partial.lastError !== undefined) {
      this.currentState.lastError = partial.lastError;
    }

    const isRunning = !!this.currentState.activeTool;
    AppStorage.setOrCreate('agentIsRunning', isRunning);

    let statusText = '待命';
    if (this.currentState.activeTool) {
      statusText = `执行工具: ${this.currentState.activeTool}`;
      AppStorage.setOrCreate('agentCurrentTool', `${this.currentState.activeTool}: ${this.currentState.activeAction || ''}`);
    } else if (this.currentState.phase === 'starting') {
      statusText = 'DSH 引擎启动中...';
      AppStorage.setOrCreate('agentCurrentTool', '');
    } else if (this.currentState.phase === 'running') {
      statusText = 'DSH 引擎就绪';
      AppStorage.setOrCreate('agentCurrentTool', '');
    } else if (this.currentState.phase === 'error') {
      statusText = `错误: ${this.currentState.lastError || ''}`;
      AppStorage.setOrCreate('agentCurrentTool', '');
    } else {
      AppStorage.setOrCreate('agentCurrentTool', '');
    }
    AppStorage.setOrCreate('agentStatusText', statusText);

    for (const listener of this.stateListeners) {
      try {
        listener(this.currentState);
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'Listener error: %{public}s', `${err}`);
      }
    }
  }

  reportStartError(message: string): void {
    this.updateState({
      phase: 'error',
      isConnected: false,
      port: 0,
      baseUrl: '',
      lastError: message
    });
  }

  async startEngine(runtimeRoot: string, workspaceRoot: string): Promise<boolean> {
    if (this.isEngineRunning()) {
      return true;
    }
    if (this.startEnginePromise) {
      return this.startEnginePromise;
    }
    this.startEnginePromise = this.startEngineInner(runtimeRoot, workspaceRoot);
    try {
      return await this.startEnginePromise;
    } finally {
      if (!this.isEngineRunning()) {
        this.startEnginePromise = null;
      }
    }
  }

  private async startEngineInner(runtimeRoot: string, workspaceRoot: string): Promise<boolean> {
    this.workspaceRoot = workspaceRoot;
    this.engineStartEpochMs = Date.now();
    this.updateState({
      phase: 'starting',
      isConnected: false,
      port: 0,
      baseUrl: '',
      authToken: undefined,
      lastError: undefined
    });

    try {
      dshHostStartNative({
        runtimeRoot: runtimeRoot,
        workspaceRoot: workspaceRoot
      });
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'dshHostStartNative error: %{public}s', `${e}`);
    }

    // Poll until running or timeout (60s for first-launch compile cache generation)
    const startTime = this.engineStartEpochMs;
    let isRunning = false;
    let finalUrl = '';
    let finalPort = 0;
    let finalToken = '';
    let lastErrorMsg = '';

    while (Date.now() - startTime < 60000) {
      const snap = dshHostGetSnapshotNative();
      if (snap.phase === 'running' && snap.port > 0) {
        isRunning = true;
        finalPort = snap.port;
        finalUrl = snap.baseUrl;
        finalToken = snap.token;
        break;
      }
      if (snap.phase === 'error' || snap.phase === 'exited') {
        const errParts = [snap.errorCode, snap.errorMessage].filter((s) => s && s.trim().length > 0);
        lastErrorMsg = errParts.length > 0 ? errParts.join(': ') : `DSH 进程异常退出 (${snap.phase})`;
        hilog.error(DOMAIN, TAG, 'DSH engine failed to start: %{public}s', lastErrorMsg);
        break;
      }
      await new Promise<void>((resolve) => setTimeout(resolve, 25));
    }

    if (isRunning) {
      DshToolBridge.getInstance().start();
      const elapsedMs = Date.now() - this.engineStartEpochMs;
      this.updateState({
        phase: 'running',
        isConnected: true,
        port: finalPort,
        baseUrl: finalUrl,
        authToken: finalToken
      });
      hilog.info(DOMAIN, TAG, '[Startup] In-process DeepSeek Harness engine ready in %{public}d ms on %{public}s', elapsedMs, finalUrl);
      return true;
    } else {
      const errDetail = lastErrorMsg.length > 0 ? lastErrorMsg : 'DSH engine start timed out (60s)';
      this.updateState({
        phase: 'error',
        isConnected: false,
        port: 0,
        baseUrl: '',
        lastError: errDetail
      });
      hilog.error(DOMAIN, TAG, 'Engine start failed: %{public}s', errDetail);
      return false;
    }
  }

  stopEngine(): void {
    this.startEnginePromise = null;
    DshToolBridge.getInstance().stop();
    dshHostStopNative();
    this.updateState({
      phase: 'idle',
      isConnected: false,
      port: 0,
      baseUrl: '',
      activeTool: undefined,
      activeAction: undefined
    });
  }
}
