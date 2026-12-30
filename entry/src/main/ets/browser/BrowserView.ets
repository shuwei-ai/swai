/*
 * BrowserView: DSH-styled Native ArkWeb Browser Component.
 * Replicates DSH's clean sidebar-browser aesthetic (minimal flat toolbar,
 * semantic light/dark surfaces, native SymbolGlyph icons, external browser jump,
 * and unobtrusive overflow menu) backed by HarmonyOS ArkWeb + CDP 9222.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import webview from '@ohos.web.webview';
import promptAction from '@ohos.promptAction';
import hilog from '@ohos.hilog';
import { common, Want } from '@kit.AbilityKit';
import { BrowserManager } from './BrowserManager';
import { BrowserPipState } from './BrowserPipState';

const DESKTOP_CHROME_UA =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

interface PopupWindowEntry {
  id: number;
  controller: webview.WebviewController;
  title: string;
  url: string;
}

@Component
export struct BrowserView {
  @Prop compactMode: boolean = false;
  onSwitchToAgent?: () => void = undefined;
  onHide?: () => void = undefined;
  onTitleChange?: (title: string) => void = undefined;
  onCdpStatusChange?: (connected: boolean) => void = undefined;

  @State private urlInput: string = 'https://developer.huawei.com';
  @State private currentLoadedUrl: string = 'https://developer.huawei.com';
  @State private pageTitle: string = '浏览器';
  @State private isLoading: boolean = false;
  @State private progressValue: number = 0;
  @State private canGoBack: boolean = false;
  @State private canGoForward: boolean = false;
  @State private cdpConnected: boolean = false;
  @State private isAddressFocused: boolean = false;
  @State private useDesktopUa: boolean = true;
  @State private popupWindows: PopupWindowEntry[] = [];
  @StorageProp('appForegroundTick') @Watch('onAppForegroundTick') appForegroundTick: number = 0;

  private nextPopupId: number = 1;
  private browserManager: BrowserManager = BrowserManager.getInstance();
  private pipState: BrowserPipState = BrowserPipState.getInstance();
  private initialSrc: string = 'about:blank';
  private webAttached: boolean = false;
  private renderNeedsRecover: boolean = false;
  private recoverAttempts: number = 0;
  private lastRecoverMs: number = 0;

  aboutToAppear(): void {
    this.browserManager.init(9222);
    try {
      webview.WebCookieManager.putAcceptCookieEnabled(true);
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
    } catch (_e) {}
    this.initialSrc = this.browserManager.consumeInitialSrc();
    this.urlInput = this.initialSrc;
    this.currentLoadedUrl = this.initialSrc;
    this.pageTitle = this.browserManager.currentTitle || '浏览器';
    this.cdpConnected = this.browserManager.cdpConnected;
    this.checkCdpConnection();
  }

  aboutToDisappear(): void {
    this.webAttached = false;
    this.browserManager.notifyViewDisappear();
  }

  private onAppForegroundTick(): void {
    if (this.renderNeedsRecover && this.webAttached) {
      this.recoverWebview('foreground');
    }
  }

  private handleRenderExited(exitReason: number): void {
    const inBg = AppStorage.get<boolean>('appInBackground') === true;
    hilog.warn(0x3F00, 'BrowserView', '[BrowserHealth] ArkWeb render process exited (reason=%{public}d, inBackground=%{public}s)',
      exitReason, inBg ? 'true' : 'false');
    this.renderNeedsRecover = true;
    this.isLoading = false;
    if (!inBg && this.webAttached) {
      this.recoverWebview(`render_exited_${exitReason}`);
    }
  }

  private recoverWebview(reason: string): void {
    const now = Date.now();
    if (now - this.lastRecoverMs > 30000) {
      this.recoverAttempts = 0;
    }
    if (this.recoverAttempts >= 3) {
      hilog.error(0x3F00, 'BrowserView', '[BrowserHealth] Aborting auto-recover after %{public}d attempts (reason=%{public}s)',
        this.recoverAttempts, reason);
      this.renderNeedsRecover = false;
      return;
    }
    this.recoverAttempts++;
    this.lastRecoverMs = now;
    this.renderNeedsRecover = false;
    const target = (this.currentLoadedUrl || this.browserManager.currentUrl || '').trim();
    hilog.info(0x3F00, 'BrowserView', '[BrowserHealth] Recovering BrowserView (reason=%{public}s, attempt=%{public}d, url=%{public}s)',
      reason, this.recoverAttempts, target);
    try {
      if (target && target !== 'about:blank') {
        this.browserManager.controller.loadUrl(target);
      } else {
        this.browserManager.controller.refresh();
      }
    } catch (err) {
      hilog.warn(0x3F00, 'BrowserView', '[BrowserHealth] Recover loadUrl failed: %{public}s', `${err}`);
    }
  }

  private closePopupWindow(id: number): void {
    this.popupWindows = this.popupWindows.filter((item: PopupWindowEntry) => item.id !== id);
  }

  private updatePopupMeta(id: number, title?: string, url?: string): void {
    this.popupWindows = this.popupWindows.map((item: PopupWindowEntry): PopupWindowEntry => {
      if (item.id !== id) {
        return item;
      }
      return {
        id: item.id,
        controller: item.controller,
        title: title !== undefined && title.trim().length > 0 ? title : item.title,
        url: url !== undefined && url.trim().length > 0 ? url : item.url
      };
    });
  }

  private async checkCdpConnection(): Promise<void> {
    const ok = await this.browserManager.ensureCdpConnected();
    this.cdpConnected = ok;
    if (this.onCdpStatusChange) {
      this.onCdpStatusChange(ok);
    }
  }

  private loadUrl(raw: string): void {
    let target = raw.trim();
    if (!target) {
      return;
    }
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      if (target.includes('.') && !target.includes(' ')) {
        target = 'https://' + target;
      } else {
        target = `https://cn.bing.com/search?q=${encodeURIComponent(target)}`;
      }
    }
    this.urlInput = target;
    this.currentLoadedUrl = target;
    try {
      this.browserManager.controller.loadUrl(target);
      this.pipState.addRecentPage(target, target);
    } catch (err) {
      promptAction.showToast({ message: `加载失败: ${err}`, duration: 2200 });
    }
  }

  private openInSystemBrowser(): void {
    const target = (this.currentLoadedUrl || this.urlInput || '').trim();
    if (!target || target === 'about:blank') {
      promptAction.showToast({ message: '当前没有可打开的网页地址', duration: 1500 });
      return;
    }
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: target
      };
      ctx.startAbility(want).catch((err: Error) => {
        promptAction.showToast({ message: `无法唤起系统浏览器: ${err.message}`, duration: 2000 });
      });
    } catch (_e) {
      promptAction.showToast({ message: '无法唤起系统浏览器', duration: 1800 });
    }
  }

  @Builder
  private buildOverflowMenu() {
    Menu() {
      MenuItem({
        content: this.cdpConnected ? 'CDP 9222 · 已连接' : 'CDP 9222 · 点击重连'
      })
        .onClick(() => {
          this.checkCdpConnection();
          promptAction.showToast({
            message: this.cdpConnected
              ? 'CDP 协议连接正常 (127.0.0.1:9222)'
              : '正在尝试重连 CDP 调试端点...',
            duration: 1800
          });
        })

      MenuItem({
        content: this.useDesktopUa ? '切换为系统默认 UA（当前：桌面版）' : '切换为桌面版 UA（当前：系统默认）'
      })
        .onClick(() => {
          this.useDesktopUa = !this.useDesktopUa;
          try {
            this.browserManager.controller.setCustomUserAgent(this.useDesktopUa ? DESKTOP_CHROME_UA : '');
            this.browserManager.controller.refresh();
          } catch (_e) {}
          promptAction.showToast({
            message: this.useDesktopUa ? '已切换为桌面版 UA' : '已恢复系统默认 UA',
            duration: 1500
          });
        })

      MenuItem({
        content: '在系统浏览器中打开'
      })
        .onClick(() => {
          this.openInSystemBrowser();
        })

      MenuItem({
        content: '清理缓存与 Cookie'
      })
        .onClick(async () => {
          await this.browserManager.clearCacheAndCookies();
          promptAction.showToast({ message: '浏览器缓存与 Cookie 已清空', duration: 1800 });
        })
    }
  }

  build() {
    Column() {
      // 1. DSH-style Minimal Navigation Toolbar (hidden in Mini PiP mode)
      if (!this.compactMode) {
        Row({ space: 4 }) {
          // Back
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(15)
              .fontColor([this.canGoBack ? $r('sys.color.icon_secondary') : $r('sys.color.icon_fourth')])
          }
          .width(28)
          .height(28)
          .padding(0)
          .borderRadius(7)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .enabled(this.canGoBack)
          .onClick(() => {
            try {
              if (this.browserManager.controller.accessBackward()) {
                this.browserManager.controller.backward();
              }
            } catch (_e) {}
          })

          // Forward
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(15)
              .fontColor([this.canGoForward ? $r('sys.color.icon_secondary') : $r('sys.color.icon_fourth')])
          }
          .width(28)
          .height(28)
          .padding(0)
          .borderRadius(7)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .enabled(this.canGoForward)
          .onClick(() => {
            try {
              if (this.browserManager.controller.accessForward()) {
                this.browserManager.controller.forward();
              }
            } catch (_e) {}
          })

          // Reload / Stop
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph(this.isLoading ? $r('sys.symbol.xmark') : $r('sys.symbol.arrow_clockwise'))
              .fontSize(14)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(28)
          .height(28)
          .padding(0)
          .borderRadius(7)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            try {
              if (this.isLoading) {
                this.browserManager.controller.stop();
                this.isLoading = false;
              } else {
                this.browserManager.controller.refresh();
              }
            } catch (_e) {}
          })

          // DSH-style Rounded Address Box
          Row() {
            TextInput({ text: this.urlInput, placeholder: '输入 HTTP(S) 地址或搜索' })
              .height(28)
              .layoutWeight(1)
              .fontSize(12)
              .fontColor($r('sys.color.font_primary'))
              .placeholderColor($r('sys.color.font_tertiary'))
              .placeholderFont({ size: 12 })
              .backgroundColor(Color.Transparent)
              .padding({ left: 9, right: 4, top: 0, bottom: 0 })
              .onEditChange((isEditing: boolean) => {
                this.isAddressFocused = isEditing;
              })
              .onChange((val: string) => {
                this.urlInput = val;
              })
              .onSubmit(() => {
                this.loadUrl(this.urlInput);
              })

            if (this.isAddressFocused && this.urlInput.length > 0) {
              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(12)
                  .constraintSize({ minWidth: 12, minHeight: 12 })
                  .fontColor([$r('sys.color.icon_tertiary')])
              }
              .width(22)
              .height(22)
              .padding(0)
              .margin({ right: 3 })
              .borderRadius(6)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.urlInput = '';
              })
            }
          }
          .height(30)
          .layoutWeight(1)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .borderRadius(8)
          .border({
            width: this.isAddressFocused ? 1 : 0.5,
            color: this.isAddressFocused ? $r('sys.color.icon_emphasize') : $r('sys.color.comp_divider')
          })
          .alignItems(VerticalAlign.Center)

          // External System Browser Jump (DSH IconRightUpOutlineRegular)
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(14)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(28)
          .height(28)
          .padding(0)
          .borderRadius(7)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.openInSystemBrowser();
          })

          // Overflow Menu (CDP status + Clear Cache)
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
              .fontSize(14)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(28)
          .height(28)
          .padding(0)
          .borderRadius(7)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .bindMenu(this.buildOverflowMenu())
        }
        .width('100%')
        .height(40)
        .padding({ left: 6, right: 6, top: 5, bottom: 5 })
        .backgroundColor($r('sys.color.background_primary'))
        .border({ width: { bottom: 0.5 }, color: $r('sys.color.comp_divider') })
        .alignItems(VerticalAlign.Center)

        // 2. Thin Loading Progress Hairline
        if (this.isLoading) {
          Progress({ value: this.progressValue, total: 100, type: ProgressType.Linear })
            .color($r('sys.color.icon_emphasize'))
            .backgroundColor(Color.Transparent)
            .height(2)
            .width('100%')
        }
      }

      // 3. Full-height ArkWeb Viewport + Real Child Popup Web Layer (preserves window.opener for OAuth)
      Stack() {
        Web({ src: this.initialSrc, controller: this.browserManager.controller })
          .onControllerAttached(() => {
            this.webAttached = true;
            try {
              this.browserManager.controller.setCustomUserAgent(this.useDesktopUa ? DESKTOP_CHROME_UA : '');
            } catch (err) {
              hilog.warn(0x3F00, 'BrowserView', 'onControllerAttached setCustomUserAgent error: %{public}s', `${err}`);
            }
            this.browserManager.notifyControllerAttached();
            const pending = this.browserManager.consumePendingUrl();
            if (pending.length > 0 && pending !== this.currentLoadedUrl) {
              this.urlInput = pending;
              this.currentLoadedUrl = pending;
              try {
                this.browserManager.controller.loadUrl(pending);
              } catch (err) {
                hilog.warn(0x3F00, 'BrowserView', 'onControllerAttached loadUrl error: %{public}s', `${err}`);
              }
            } else if (this.renderNeedsRecover) {
              this.recoverWebview('controller_attached');
            }
            this.checkCdpConnection();
          })
          .domStorageAccess(true)
          .fileAccess(true)
          .imageAccess(true)
          .javaScriptAccess(true)
          .onlineImageAccess(true)
          .databaseAccess(true)
          .multiWindowAccess(true)
          .allowWindowOpenMethod(true)
          .mixedMode(MixedMode.All)
          .zoomAccess(true)
          .overviewModeAccess(true)
          .metaViewport(true)
          .horizontalScrollBarAccess(true)
          .verticalScrollBarAccess(true)
          .overScrollMode(OverScrollMode.ALWAYS)
          .nestedScroll({
            scrollForward: NestedScrollMode.SELF_FIRST,
            scrollBackward: NestedScrollMode.SELF_FIRST
          })
          .width('100%')
          .height('100%')
          .onWindowNew((event) => {
            if (event && event.handler) {
              try {
                const popController = new webview.WebviewController();
                const popId = this.nextPopupId++;
                const targetUrl = (event.targetUrl && event.targetUrl !== 'about:blank') ? event.targetUrl : '';
                const entry: PopupWindowEntry = {
                  id: popId,
                  controller: popController,
                  title: '授权登录',
                  url: targetUrl
                };
                this.popupWindows = [...this.popupWindows, entry];
                event.handler.setWebController(popController);
              } catch (_e) {
                try {
                  event.handler.setWebController(null);
                } catch (_e2) {}
              }
            }
          })
          .onPageBegin((event) => {
            if (event) {
              this.isLoading = true;
              this.urlInput = event.url;
              this.currentLoadedUrl = event.url;
              this.browserManager.onPageBegin(event.url);
            }
          })
          .onProgressChange((event) => {
            if (event) {
              this.progressValue = event.newProgress;
              if (event.newProgress >= 100) {
                this.isLoading = false;
              }
            }
          })
          .onTitleReceive((event) => {
            if (event && event.title) {
              this.pageTitle = event.title;
              this.browserManager.currentTitle = event.title;
              if (this.onTitleChange) {
                this.onTitleChange(event.title);
              }
            }
          })
          .onPageEnd((event) => {
            if (event) {
              this.isLoading = false;
              this.renderNeedsRecover = false;
              this.recoverAttempts = 0;
              this.urlInput = event.url;
              this.currentLoadedUrl = event.url;
              this.browserManager.onPageEnd(event.url);
              try {
                this.canGoBack = this.browserManager.controller.accessBackward();
                this.canGoForward = this.browserManager.controller.accessForward();
                const title = this.browserManager.controller.getTitle();
                if (title) {
                  this.pageTitle = title;
                  this.browserManager.currentTitle = title;
                  if (this.onTitleChange) {
                    this.onTitleChange(title);
                  }
                }
              } catch (_e) {}

              // Inject smooth touch-scroll & same-tab <a target="_blank"> handler
              // (Keep window.open untouched so OAuth popups preserve window.opener!)
              try {
                const helperScript = `
                  (() => {
                    try {
                      if (!window.__swaiBlankLinkHooked) {
                        window.__swaiBlankLinkHooked = true;
                        document.addEventListener('click', function(e) {
                          var el = e.target;
                          while (el && el.tagName !== 'A' && el !== document.body) {
                            el = el.parentElement;
                          }
                          if (el && el.tagName === 'A' && el.getAttribute('target') === '_blank') {
                            el.removeAttribute('target');
                          }
                        }, true);
                      }
                      if (!document.getElementById('swai_touch_scroll_style')) {
                        var st = document.createElement('style');
                        st.id = 'swai_touch_scroll_style';
                        st.textContent = 'html, body { overflow-x: auto !important; overflow-y: auto !important; -webkit-overflow-scrolling: touch !important; touch-action: pan-x pan-y pinch-zoom !important; }';
                        document.head.appendChild(st);
                      }
                    } catch(e) {}
                  })()
                `;
                this.browserManager.controller.runJavaScript(helperScript);
              } catch (_err) {}

              this.checkCdpConnection();
            }
          })
          .onRenderExited((event: OnRenderExitedEvent) => {
            this.handleRenderExited(event ? event.renderExitReason : -1);
          })
          .onRenderProcessNotResponding((data: RenderProcessNotRespondingData) => {
            const inBg = AppStorage.get<boolean>('appInBackground') === true;
            hilog.warn(0x3F00, 'BrowserView', '[BrowserHealth] ArkWeb render process not responding (reason=%{public}d, inBackground=%{public}s)',
              data ? data.reason : -1, inBg ? 'true' : 'false');
            if (!inBg && this.webAttached) {
              this.recoverWebview('render_not_responding');
            } else {
              this.renderNeedsRecover = true;
            }
          })
          .onErrorReceive((event) => {
            if (event) {
              this.isLoading = false;
              this.browserManager.onError(event);
            }
          })

        // Child Popup Web Overlay(s) for OAuth / window.open() flows (e.g. Google Sign-In on X)
        ForEach(this.popupWindows, (popup: PopupWindowEntry) => {
          Column() {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.compass'))
                .fontSize(14)
                .fontColor([$r('sys.color.icon_secondary')])

              Column({ space: 1 }) {
                Text(popup.title || '授权窗口')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('sys.color.font_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (popup.url.length > 0) {
                  Text(popup.url)
                    .fontSize(10)
                    .fontColor($r('sys.color.font_tertiary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(28)
              .height(28)
              .padding(0)
              .borderRadius(7)
              .backgroundColor(Color.Transparent)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.closePopupWindow(popup.id);
              })
            }
            .width('100%')
            .height(38)
            .padding({ left: 10, right: 6 })
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .border({ width: { bottom: 0.5 }, color: $r('sys.color.comp_divider') })
            .alignItems(VerticalAlign.Center)

            Web({ src: '', controller: popup.controller })
              .onControllerAttached(() => {
                try {
                  popup.controller.setCustomUserAgent(this.useDesktopUa ? DESKTOP_CHROME_UA : '');
                } catch (_e) {}
              })
              .domStorageAccess(true)
              .fileAccess(true)
              .imageAccess(true)
              .javaScriptAccess(true)
              .onlineImageAccess(true)
              .databaseAccess(true)
              .multiWindowAccess(true)
              .allowWindowOpenMethod(true)
              .mixedMode(MixedMode.All)
              .zoomAccess(true)
              .metaViewport(true)
              .width('100%')
              .layoutWeight(1)
              .onPageBegin((ev) => {
                if (ev && ev.url) {
                  this.updatePopupMeta(popup.id, undefined, ev.url);
                }
              })
              .onTitleReceive((ev) => {
                if (ev && ev.title) {
                  this.updatePopupMeta(popup.id, ev.title, undefined);
                }
              })
              .onWindowExit(() => {
                this.closePopupWindow(popup.id);
              })
              .onWindowNew((ev) => {
                if (ev && ev.handler) {
                  try {
                    const nestedController = new webview.WebviewController();
                    const nestedId = this.nextPopupId++;
                    this.popupWindows = [...this.popupWindows, {
                      id: nestedId,
                      controller: nestedController,
                      title: '授权窗口',
                      url: ev.targetUrl || ''
                    }];
                    ev.handler.setWebController(nestedController);
                  } catch (_e) {
                    try {
                      ev.handler.setWebController(null);
                    } catch (_e2) {}
                  }
                }
              })
          }
          .width('100%')
          .height('100%')
          .backgroundColor($r('sys.color.background_primary'))
        }, (popup: PopupWindowEntry) => String(popup.id))
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.background_primary'))
  }
}
