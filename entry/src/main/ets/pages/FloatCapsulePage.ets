/*
 * FloatCapsulePage: Compact dark-island floating control capsule (`swai_float_capsule`).
 *
 * Interactions:
 * - Drag anywhere on the capsule to reposition (`PanGesture` -> `moveWindowTo`).
 * - Tap the status area to expand/collapse the step timeline & full controls.
 * - Running state: tap [暂停] to gracefully pause, tap [返回] to bring Swai to foreground.
 * - Paused state: tap [继续] to resume same session, tap [中止] to cancel and dismiss.
 * - Instant `opacity(0)` when `aiOverlayCaptureHidden` is true (clean screenshots/OCR).
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { AiFloatOverlayManager } from '../window/AiFloatOverlayManager';

@Entry
@Component
struct FloatCapsulePage {
  @StorageProp('aiOverlayStatus') status: string = 'running';
  @StorageProp('aiOverlayHeadline') headline: string = '正在执行任务';
  @StorageProp('aiOverlaySubtext') subtext: string = '点按展开 · 可随时暂停或中止';
  @StorageProp('aiOverlayAppLabel') appLabel: string = '';
  @StorageProp('aiOverlayStepCount') stepCount: number = 0;
  @StorageProp('aiOverlayElapsedSec') elapsedSec: number = 0;
  @StorageProp('aiOverlayProgressPct') progressPct: number = 16;
  @StorageProp('aiOverlayExpanded') expanded: boolean = false;
  @StorageProp('aiOverlayCaptureHidden') captureHidden: boolean = false;
  @StorageProp('aiOverlayPaused') paused: boolean = false;
  @StorageProp('aiOverlayRecentSteps') recentSteps: string[] = [];

  private getAccentColor(): string {
    if (this.paused || this.status === 'paused') {
      return '#94A3B8';
    }
    if (this.status === 'confirm') {
      return '#F59E0B';
    }
    if (this.status === 'done') {
      return '#10B981';
    }
    if (this.status === 'error') {
      return '#EF4444';
    }
    return '#60A5FA';
  }

  private formatElapsed(sec: number): string {
    const safe = Math.max(0, Math.floor(sec));
    const m = Math.floor(safe / 60);
    const s = safe % 60;
    if (m > 0) {
      return `${m}:${s < 10 ? '0' : ''}${s}`;
    }
    return `${s}s`;
  }

  private getMetaLine(): string {
    const parts: string[] = [];
    if (this.appLabel.length > 0) {
      parts.push(this.appLabel);
    }
    if (this.stepCount > 0) {
      parts.push(`第 ${this.stepCount} 步`);
    }
    if (this.elapsedSec > 0) {
      parts.push(this.formatElapsed(this.elapsedSec));
    }
    if (parts.length === 0) {
      return this.paused ? '已暂停 · 可手动操作' : 'AI 托管中';
    }
    return parts.join(' · ');
  }

  build() {
    Column() {
      // Top compact capsule bar (always visible)
      Row({ space: 8 }) {
        // Status indicator dot
        Circle({ width: 9, height: 9 })
          .fill(this.getAccentColor())
          .shadow({
            radius: 6,
            color: this.getAccentColor(),
            offsetX: 0,
            offsetY: 0
          })

        // Headline & meta (tap to expand/collapse)
        Column({ space: 2 }) {
          Text(this.paused ? '已暂停 · 可手动操作' : (this.headline.length > 0 ? this.headline : '正在执行任务'))
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F8FAFC')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.getMetaLine())
            .fontSize(10.5)
            .fontColor('#94A3B8')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onClick(() => {
          void AiFloatOverlayManager.getInstance().toggleExpanded();
        })

        // Two-stage right-side action buttons:
        // Running: [ 暂停 ] + [ 返回 ]
        // Paused:  [ 继续 ] + [ 中止 ]
        if (this.paused) {
          Row() {
            Text('继续')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#0F172A')
          }
          .height(28)
          .padding({ left: 10, right: 10 })
          .borderRadius(14)
          .backgroundColor('#60A5FA')
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            AiFloatOverlayManager.getInstance().triggerTogglePause();
          })

          Row() {
            Text('中止')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FCA5A5')
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .borderRadius(14)
          .backgroundColor('rgba(239, 68, 68, 0.22)')
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            AiFloatOverlayManager.getInstance().triggerStop();
          })
        } else {
          Row() {
            Text('暂停')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#E2E8F0')
          }
          .height(28)
          .padding({ left: 10, right: 10 })
          .borderRadius(14)
          .backgroundColor('rgba(255, 255, 255, 0.10)')
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            AiFloatOverlayManager.getInstance().triggerTogglePause();
          })

          Row() {
            Text('返回')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#93C5FD')
          }
          .height(28)
          .padding({ left: 9, right: 9 })
          .borderRadius(14)
          .backgroundColor('rgba(59, 130, 246, 0.18)')
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            AiFloatOverlayManager.getInstance().triggerReturnToApp();
          })
        }
      }
      .width('100%')
      .height(48)
      .padding({ left: 12, right: 8 })
      .alignItems(VerticalAlign.Center)

      // Expanded drawer: progress bar, recent steps timeline, and explicit controls
      if (this.expanded) {
        Column({ space: 8 }) {
          // Subtle progress bar
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width('100%')
              .height(3)
              .borderRadius(1.5)
              .backgroundColor('rgba(255, 255, 255, 0.10)')
            Row()
              .width(`${Math.max(8, Math.min(100, this.progressPct))}%`)
              .height(3)
              .borderRadius(1.5)
              .backgroundColor(this.getAccentColor())
          }
          .width('100%')
          .height(3)

          // Recent steps timeline
          Column({ space: 4 }) {
            if (this.recentSteps.length > 0) {
              ForEach(this.recentSteps, (step: string, idx: number) => {
                Row({ space: 6 }) {
                  Circle({ width: 4.5, height: 4.5 })
                    .fill(idx === 0 ? this.getAccentColor() : 'rgba(148, 163, 184, 0.55)')
                  Text(step)
                    .fontSize(11)
                    .fontColor(idx === 0 ? '#E2E8F0' : '#94A3B8')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }, (step: string, idx: number) => `${idx}_${step}`)
            } else {
              Text(this.subtext.length > 0 ? this.subtext : '可随时暂停接管或中止任务')
                .fontSize(11)
                .fontColor('#94A3B8')
                .maxLines(2)
            }
          }
          .width('100%')
          .height(92)
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Start)

          // Bottom action bar
          Row({ space: 8 }) {
            Row() {
              Text('中止任务')
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FCA5A5')
            }
            .layoutWeight(1)
            .height(30)
            .borderRadius(15)
            .backgroundColor('rgba(239, 68, 68, 0.18)')
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              AiFloatOverlayManager.getInstance().triggerStop();
            })

            Row() {
              Text('收起')
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#CBD5E1')
            }
            .width(68)
            .height(30)
            .borderRadius(15)
            .backgroundColor('rgba(255, 255, 255, 0.08)')
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              void AiFloatOverlayManager.getInstance().setExpanded(false);
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 10, top: 2 })
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(24)
    .linearGradient({
      angle: 180,
      colors: [
        ['#EB212228', 0.0],
        ['#F2131418', 1.0]
      ]
    })
    .border({
      width: 1,
      color: 'rgba(255, 255, 255, 0.14)'
    })
    .shadow({
      radius: 18,
      color: 'rgba(0, 0, 0, 0.45)',
      offsetX: 0,
      offsetY: 6
    })
    .opacity(this.captureHidden ? 0 : 1)
    .accessibilityLevel('no-hide-descendants')
    .gesture(
      PanGesture({ distance: 4 })
        .onActionStart(() => {
          AiFloatOverlayManager.getInstance().beginDrag();
        })
        .onActionUpdate((event: GestureEvent) => {
          AiFloatOverlayManager.getInstance().updateDrag(event.offsetX, event.offsetY);
        })
        .onActionEnd(() => {
          AiFloatOverlayManager.getInstance().endDrag();
        })
    )
  }
}
