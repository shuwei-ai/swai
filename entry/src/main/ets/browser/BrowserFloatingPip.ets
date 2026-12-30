/*
 * BrowserFloatingPip: DSH-style Right-Side Sliding Browser Drawer + Mini PiP.
 *
 * Modes:
 * - EXPANDED: Full-height right-side sliding drawer matching DSH's sidebar-browser
 *   design (scrim backdrop, swipe-right to close, semantic Light/Dark surfaces,
 *   SymbolGlyph controls, and one-tap shrink to Mini PiP).
 * - MINI: Draggable corner Picture-in-Picture viewport with edge snapping and
 *   running/attention glow border.
 * - HIDDEN: Kept mounted off-screen so ArkWeb + CDP 9222 stay persistently alive.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import display from '@ohos.display';
import promptAction from '@ohos.promptAction';
import { BrowserManager } from './BrowserManager';
import { BrowserPipState, PipMode, PipGlowStatus } from './BrowserPipState';
import { BrowserView } from './BrowserView';

@Component
export struct BrowserFloatingPip {
  @State private pipMode: PipMode = PipMode.HIDDEN;
  @State private glowStatus: PipGlowStatus = PipGlowStatus.NORMAL;
  @State private hasActivated: boolean = false;
  @State private currentTitle: string = '浏览器';
  @State private cdpConnected: boolean = false;

  // Mini PiP window coordinates (in vp)
  @State private posX: number = 210;
  @State private posY: number = 440;
  @State private isDragging: boolean = false;
  @State private attentionAlpha: number = 1.0;

  // Right-side Drawer animation state
  @State private drawerDragOffsetX: number = 0;

  private startPosX: number = 210;
  private startPosY: number = 440;

  // Screen metrics
  private screenWidthVp: number = 380;
  private screenHeightVp: number = 800;

  private pipState: BrowserPipState = BrowserPipState.getInstance();
  private browserManager: BrowserManager = BrowserManager.getInstance();
  private unsubscribe?: () => void = undefined;
  private attentionTimer: number = -1;

  aboutToAppear(): void {
    this.updateScreenDimensions();
    this.currentTitle = this.browserManager.currentTitle || '浏览器';
    this.cdpConnected = this.browserManager.cdpConnected;
    this.syncState();

    this.unsubscribe = this.pipState.subscribe(() => {
      this.syncState();
    });

    // Default Mini PiP dock position: Bottom-Right above input bar
    this.posX = Math.max(12, this.screenWidthVp - 154);
    this.posY = Math.max(64, this.screenHeightVp - 330);
  }

  aboutToDisappear(): void {
    if (this.unsubscribe) {
      this.unsubscribe();
    }
    if (this.attentionTimer !== -1) {
      clearInterval(this.attentionTimer);
      this.attentionTimer = -1;
    }
  }

  private updateScreenDimensions(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      const density = disp.densityPixels || 3.0;
      this.screenWidthVp = Math.floor(disp.width / density);
      this.screenHeightVp = Math.floor(disp.height / density);
    } catch (_e) {
      this.screenWidthVp = 380;
      this.screenHeightVp = 800;
    }
  }

  private syncState(): void {
    const nextMode = this.pipState.mode;
    this.glowStatus = this.pipState.glowStatus;
    this.currentTitle = this.browserManager.currentTitle || this.currentTitle || '浏览器';
    this.cdpConnected = this.browserManager.cdpConnected;

    if (nextMode !== PipMode.HIDDEN && !this.hasActivated) {
      this.hasActivated = true;
    }

    if (nextMode !== this.pipMode) {
      animateTo({ duration: 260, curve: Curve.FastOutSlowIn }, () => {
        this.pipMode = nextMode;
        this.drawerDragOffsetX = 0;
      });
    }

    if (this.glowStatus === PipGlowStatus.ATTENTION) {
      this.startBreathingGlow();
    } else {
      if (this.attentionTimer !== -1) {
        clearInterval(this.attentionTimer);
        this.attentionTimer = -1;
      }
      this.attentionAlpha = 1.0;
    }
  }

  private startBreathingGlow(): void {
    if (this.attentionTimer !== -1) {
      return;
    }
    let fading = true;
    this.attentionTimer = setInterval(() => {
      animateTo({ duration: 600, curve: Curve.EaseInOut }, () => {
        this.attentionAlpha = fading ? 0.35 : 1.0;
      });
      fading = !fading;
    }, 650);
  }

  private getDrawerWidth(): number {
    return Math.min(420, Math.max(300, Math.round(this.screenWidthVp * 0.92)));
  }

  private getContainerWidth(): number {
    if (this.pipMode === PipMode.EXPANDED) {
      return this.getDrawerWidth();
    }
    if (this.pipMode === PipMode.MINI) {
      return 142;
    }
    return this.getDrawerWidth();
  }

  private getContainerHeight(): number {
    if (this.pipMode === PipMode.MINI) {
      return 228;
    }
    return this.screenHeightVp;
  }

  private getContainerPosX(): number {
    if (this.pipMode === PipMode.EXPANDED) {
      return Math.max(0, this.screenWidthVp - this.getDrawerWidth()) + Math.max(0, this.drawerDragOffsetX);
    }
    if (this.pipMode === PipMode.MINI) {
      return this.posX;
    }
    return this.screenWidthVp + 24;
  }

  private getContainerPosY(): number {
    if (this.pipMode === PipMode.MINI) {
      return this.posY;
    }
    return 0;
  }

  private snapMiniToEdge(targetX: number, targetY: number): void {
    const width = 142;
    const height = 228;
    const minX = 12;
    const maxX = Math.max(minX, this.screenWidthVp - width - 12);
    const minY = 64;
    const maxY = Math.max(minY, this.screenHeightVp - height - 76);

    const centerX = targetX + width / 2;
    const finalX = centerX < this.screenWidthVp / 2 ? minX : maxX;
    const finalY = Math.max(minY, Math.min(maxY, targetY));

    animateTo({ duration: 280, curve: Curve.FastOutSlowIn }, () => {
      this.posX = finalX;
      this.posY = finalY;
    });
  }

  private getStatusDotColor(): ResourceColor {
    if (this.glowStatus === PipGlowStatus.RUNNING) {
      return '#22c55e';
    }
    if (this.glowStatus === PipGlowStatus.ATTENTION) {
      return '#f59e0b';
    }
    return this.cdpConnected ? '#10b981' : $r('sys.color.icon_fourth');
  }

  private getMiniBorderColor(): ResourceColor {
    if (this.glowStatus === PipGlowStatus.RUNNING) {
      return '#22c55e';
    }
    if (this.glowStatus === PipGlowStatus.ATTENTION) {
      return '#f59e0b';
    }
    return $r('sys.color.comp_divider');
  }

  build() {
    if (this.hasActivated) {
      Stack({ alignContent: Alignment.TopStart }) {
        // 1. Scrim Backdrop (only active in Right-Side Drawer mode)
        if (this.pipMode === PipMode.EXPANDED) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(0, 0, 0, 0.28)')
            .onClick(() => {
              this.pipState.hide();
            })
        }

        // 2. Persistent Browser Container (morphs between DSH Right Drawer <-> Mini PiP)
        Column() {
          if (this.pipMode === PipMode.MINI) {
            // Compact Mini PiP Header (Draggable)
            Row({ space: 6 }) {
              Circle({ width: 6, height: 6 })
                .fill(this.getStatusDotColor())
                .opacity(this.attentionAlpha)

              Text(this.currentTitle)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)

              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.arrow_up_left_and_arrow_down_right'))
                  .fontSize(12)
                  .constraintSize({ minWidth: 12, minHeight: 12 })
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(22)
              .height(22)
              .padding(0)
              .borderRadius(6)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.pipState.showExpanded();
              })

              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(12)
                  .constraintSize({ minWidth: 12, minHeight: 12 })
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(22)
              .height(22)
              .padding(0)
              .borderRadius(6)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.pipState.hide();
              })
            }
            .width('100%')
            .height(30)
            .padding({ left: 8, right: 6 })
            .backgroundColor($r('sys.color.background_primary'))
            .border({ width: { bottom: 0.5 }, color: $r('sys.color.comp_divider') })
            .alignItems(VerticalAlign.Center)
            .priorityGesture(
              PanGesture({ fingers: 1, direction: PanDirection.All })
                .onActionStart(() => {
                  this.isDragging = true;
                  this.startPosX = this.posX;
                  this.startPosY = this.posY;
                })
                .onActionUpdate((event?: GestureEvent) => {
                  if (event) {
                    const maxX = Math.max(0, this.screenWidthVp - 142);
                    const maxY = Math.max(40, this.screenHeightVp - 228 - 40);
                    this.posX = Math.max(0, Math.min(maxX, this.startPosX + event.offsetX));
                    this.posY = Math.max(40, Math.min(maxY, this.startPosY + event.offsetY));
                  }
                })
                .onActionEnd(() => {
                  this.isDragging = false;
                  this.snapMiniToEdge(this.posX, this.posY);
                })
                .onActionCancel(() => {
                  this.isDragging = false;
                  this.snapMiniToEdge(this.posX, this.posY);
                })
            )
          } else {
            // DSH-style Right Drawer Header (Swipe right to dismiss)
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.compass'))
                .fontSize(16)
                .fontColor([$r('sys.color.icon_secondary')])

              Text(this.currentTitle)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)

              // Subtle 6vp status dot (replaces noisy CDP debug badge)
              Circle({ width: 6, height: 6 })
                .fill(this.getStatusDotColor())
                .opacity(this.attentionAlpha)

              // Shrink to Mini PiP
              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.arrow_down_right_and_arrow_up_left'))
                  .fontSize(14)
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(30)
              .height(30)
              .padding(0)
              .borderRadius(8)
              .backgroundColor(Color.Transparent)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.pipState.showMini();
                this.snapMiniToEdge(this.posX, this.posY);
              })

              // Close Drawer
              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(15)
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(30)
              .height(30)
              .padding(0)
              .borderRadius(8)
              .backgroundColor(Color.Transparent)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.pipState.hide();
              })
            }
            .width('100%')
            .padding({ top: 38, left: 12, right: 8, bottom: 8 })
            .backgroundColor($r('sys.color.background_primary'))
            .border({ width: { bottom: 0.5 }, color: $r('sys.color.comp_divider') })
            .alignItems(VerticalAlign.Center)
            .gesture(
              PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
                .onActionUpdate((event?: GestureEvent) => {
                  if (event && event.offsetX > 0) {
                    this.drawerDragOffsetX = event.offsetX;
                  }
                })
                .onActionEnd((event?: GestureEvent) => {
                  if (event && event.offsetX > 70) {
                    this.pipState.hide();
                  } else {
                    animateTo({ duration: 200, curve: Curve.FastOutSlowIn }, () => {
                      this.drawerDragOffsetX = 0;
                    });
                  }
                })
                .onActionCancel(() => {
                  animateTo({ duration: 200, curve: Curve.FastOutSlowIn }, () => {
                    this.drawerDragOffsetX = 0;
                  });
                })
            )
          }

          // 3. Persistent ArkWeb Viewport (Never unmounted so CDP 9222 stays connected)
          Stack({ alignContent: Alignment.Bottom }) {
            BrowserView({
              compactMode: this.pipMode === PipMode.MINI,
              onHide: () => {
                this.pipState.hide();
              },
              onTitleChange: (title: string) => {
                if (title && title.trim().length > 0) {
                  this.currentTitle = title;
                }
              },
              onCdpStatusChange: (connected: boolean) => {
                this.cdpConnected = connected;
              }
            })
              .width('100%')
              .height('100%')

            if (this.pipMode === PipMode.MINI) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.arrow_up_left_and_arrow_down_right'))
                  .fontSize(12)
                  .constraintSize({ minWidth: 12, minHeight: 12 })
                  .fontColor(['#ffffff'])
                Text('展开浏览')
                  .fontSize(10)
                  .fontColor('#ffffff')
                  .fontWeight(FontWeight.Medium)
              }
              .width('100%')
              .height(24)
              .backgroundColor('rgba(15, 23, 42, 0.72)')
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.pipState.showExpanded();
              })
            }
          }
          .layoutWeight(1)
          .width('100%')
        }
        .width(this.getContainerWidth())
        .height(this.getContainerHeight())
        .backgroundColor($r('sys.color.background_primary'))
        .borderRadius(
          this.pipMode === PipMode.MINI
            ? 14
            : { topLeft: 16, bottomLeft: 16, topRight: 0, bottomRight: 0 }
        )
        .border({
          width: this.pipMode === PipMode.MINI
            ? (this.glowStatus !== PipGlowStatus.NORMAL ? 2 : 0.8)
            : { left: 0.5 },
          color: this.pipMode === PipMode.MINI
            ? this.getMiniBorderColor()
            : $r('sys.color.comp_divider')
        })
        .shadow({
          radius: this.pipMode === PipMode.MINI ? 14 : 24,
          color: this.pipMode === PipMode.MINI && this.glowStatus === PipGlowStatus.ATTENTION
            ? 'rgba(245, 158, 11, 0.35)'
            : this.pipMode === PipMode.MINI && this.glowStatus === PipGlowStatus.RUNNING
              ? 'rgba(34, 197, 94, 0.30)'
              : 'rgba(0, 0, 0, 0.16)',
          offsetX: this.pipMode === PipMode.MINI ? 0 : -4,
          offsetY: this.pipMode === PipMode.MINI ? 4 : 0
        })
        .clip(true)
        .position({
          x: this.getContainerPosX(),
          y: this.getContainerPosY()
        })
        .opacity(this.pipMode !== PipMode.HIDDEN ? 1 : 0.001)
        .hitTestBehavior(this.pipMode !== PipMode.HIDDEN ? HitTestMode.Default : HitTestMode.None)
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
    }
  }
}
