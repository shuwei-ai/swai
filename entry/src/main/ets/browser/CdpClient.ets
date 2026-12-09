/*
 * Chrome DevTools Protocol (CDP) Client for ArkWeb on HarmonyOS.
 * Connects to ArkWeb's Chromium DevTools server over local TCP loopback
 * (ws://127.0.0.1:port) for connection checks and Emulation setup.
 *
 * Automated page navigation/DOM control runs in DSH via rawfile/dsh_bridge/cdp-driver.mjs.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import http from '@ohos.net.http';
import webSocket from '@ohos.net.webSocket';
import hilog from '@ohos.hilog';

const DOMAIN: number = 0x0001;
const TAG: string = 'CdpClient';

interface CdpTarget {
  id: string;
  title: string;
  type: string;
  url: string;
  webSocketDebuggerUrl?: string;
}

export interface CdpResponse {
  id?: number;
  result?: Record<string, Object>;
  error?: Record<string, Object>;
}

export class CdpClient {
  private ws: webSocket.WebSocket | null = null;
  private isConnected: boolean = false;
  private nextRequestId: number = 1;
  private pendingRequests: Map<number, (resp: CdpResponse) => void> = new Map();

  public isReady(): boolean {
    return this.isConnected && this.ws !== null;
  }

  private async discoverTargets(port: number = 9222): Promise<CdpTarget[]> {
    const req = http.createHttp();
    try {
      const res = await req.request(`http://127.0.0.1:${port}/json/list`, {
        method: http.RequestMethod.GET,
        connectTimeout: 2000,
        readTimeout: 2000
      });

      if (res.responseCode === 200 && res.result) {
        const raw = typeof res.result === 'string' ? res.result : JSON.stringify(res.result);
        const list = JSON.parse(raw) as Array<Record<string, Object>>;
        const targets: CdpTarget[] = [];
        for (let i = 0; i < list.length; i++) {
          const item = list[i];
          targets.push({
            id: (item['id'] as string) ?? '',
            title: (item['title'] as string) ?? '',
            type: (item['type'] as string) ?? '',
            url: (item['url'] as string) ?? '',
            webSocketDebuggerUrl: item['webSocketDebuggerUrl'] as string | undefined
          });
        }
        return targets;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'discoverTargets failed on port %{public}d: %{public}s', port, JSON.stringify(err));
    } finally {
      req.destroy();
    }
    return [];
  }

  /**
   * Connect to the first non-excluded page target on the given DevTools port.
   * Excludes protected origins (such as the host DSH chat WebView) so CDP never
   * attaches to the agent's own UI window.
   */
  public async connect(port: number = 9222, excludeUrlPrefixes: string[] = []): Promise<boolean> {
    if (this.isConnected) {
      return true;
    }

    const targets = await this.discoverTargets(port);
    const isExcluded = (target: CdpTarget): boolean => {
      const url = (target.url || '').trim();
      for (let j = 0; j < excludeUrlPrefixes.length; j++) {
        const prefix = excludeUrlPrefixes[j];
        if (prefix && url.startsWith(prefix)) {
          return true;
        }
      }
      return false;
    };

    let pageTarget: CdpTarget | undefined = undefined;
    for (let i = 0; i < targets.length; i++) {
      if (targets[i].type === 'page' && targets[i].webSocketDebuggerUrl && !isExcluded(targets[i])) {
        pageTarget = targets[i];
        break;
      }
    }

    if (!pageTarget) {
      for (let i = 0; i < targets.length; i++) {
        if (targets[i].webSocketDebuggerUrl && !isExcluded(targets[i])) {
          pageTarget = targets[i];
          break;
        }
      }
    }

    if (!pageTarget || !pageTarget.webSocketDebuggerUrl) {
      hilog.warn(DOMAIN, TAG, 'no non-excluded connectable CDP target found on port %{public}d (total=%{public}d)', port, targets.length);
      return false;
    }

    let wsUrl = pageTarget.webSocketDebuggerUrl;
    if (wsUrl.includes('localhost:')) {
      wsUrl = wsUrl.replace('localhost:', '127.0.0.1:');
    }

    return await this.connectWs(wsUrl);
  }

  private connectWs(url: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      try {
        if (this.ws) {
          try {
            this.ws.close();
          } catch (_e) {
            // ignore
          }
        }

        this.ws = webSocket.createWebSocket();

        let resolved = false;
        const timeoutTimer = setTimeout(() => {
          if (!resolved) {
            resolved = true;
            hilog.warn(DOMAIN, TAG, 'WebSocket connection timeout to %{public}s', url);
            resolve(false);
          }
        }, 5000);

        this.ws.on('open', (_err, _value) => {
          if (!resolved) {
            resolved = true;
            clearTimeout(timeoutTimer);
            this.isConnected = true;
            hilog.info(DOMAIN, TAG, 'CDP WebSocket connected: %{public}s', url);
            resolve(true);
          }
        });

        this.ws.on('message', (_err, value) => {
          this.handleMessage(value);
        });

        this.ws.on('error', (err) => {
          hilog.error(DOMAIN, TAG, 'CDP WebSocket error: %{public}s', JSON.stringify(err));
          if (!resolved) {
            resolved = true;
            clearTimeout(timeoutTimer);
            resolve(false);
          }
        });

        this.ws.on('close', (_err, _value) => {
          hilog.info(DOMAIN, TAG, 'CDP WebSocket closed');
          this.isConnected = false;
          this.ws = null;
        });

        this.ws.connect(url);
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'connectWs exception: %{public}s', JSON.stringify(err));
        resolve(false);
      }
    });
  }

  private handleMessage(data: string | ArrayBuffer): void {
    try {
      const text = typeof data === 'string' ? data : '';
      if (!text) {
        return;
      }

      const resp = JSON.parse(text) as CdpResponse;
      if (resp.id !== undefined && this.pendingRequests.has(resp.id)) {
        const handler = this.pendingRequests.get(resp.id);
        this.pendingRequests.delete(resp.id);
        if (handler) {
          handler(resp);
        }
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleMessage parse error: %{public}s', JSON.stringify(err));
    }
  }

  /**
   * Send JSON-RPC CDP command
   */
  public send(method: string, params?: Record<string, Object>, timeoutMs: number = 8000): Promise<CdpResponse> {
    return new Promise<CdpResponse>((resolve, reject) => {
      if (!this.ws || !this.isConnected) {
        reject(new Error('CDP WebSocket is not connected'));
        return;
      }

      const id = this.nextRequestId++;
      const req: Record<string, Object> = {
        'id': id,
        'method': method
      };
      if (params) {
        req['params'] = params;
      }

      let timeoutTimer: number = -1;
      const callback = (resp: CdpResponse) => {
        if (timeoutTimer !== -1) {
          clearTimeout(timeoutTimer);
        }
        if (resp.error) {
          reject(new Error(`CDP Error (${method}): ${JSON.stringify(resp.error)}`));
        } else {
          resolve(resp);
        }
      };

      this.pendingRequests.set(id, callback);

      timeoutTimer = setTimeout(() => {
        if (this.pendingRequests.has(id)) {
          this.pendingRequests.delete(id);
          reject(new Error(`CDP command timeout after ${timeoutMs}ms: ${method}`));
        }
      }, timeoutMs);

      this.ws.send(JSON.stringify(req), (err) => {
        if (err) {
          this.pendingRequests.delete(id);
          if (timeoutTimer !== -1) {
            clearTimeout(timeoutTimer);
          }
          reject(new Error(`CDP send failed: ${JSON.stringify(err)}`));
        }
      });
    });
  }

  public close(): void {
    if (this.ws) {
      try {
        this.ws.close();
      } catch (_e) {
        // ignore
      }
      this.ws = null;
    }
    this.isConnected = false;
    this.pendingRequests.clear();
  }
}
