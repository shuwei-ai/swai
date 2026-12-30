/*
 * SplashVideoOverlay: Fullscreen configurable video splash screen shown while DSH boots,
 * and reusable in preview mode from SettingsPage.
 *
 * Supports:
 * - `ink_whale` (default): 60fps ink-wash whale clip with light rice-paper adaptive HUD
 * - `blue_whale`: 3D deep-sea blue whale clip with dark adaptive HUD
 * - `custom`: user-picked local MP4 copied into app sandbox (`file://...`)
 * - Skip button in top-right corner to dismiss video immediately
 * - Automatic teardown on unmount once DSH becomes ready
 */
import { SplashVideoPreset } from '../service/SplashConfigManager';

@Component
export struct SplashVideoOverlay {
  @Prop preset: SplashVideoPreset = 'ink_whale';
  @Prop customVideoPath: string = '';
  @Prop muted: boolean = true;
  @Prop previewMode: boolean = false;
  @Prop dshEnginePort: number = 0;
  @Prop statusText: string = 'DeepSeek Harness 正在启动...';
  @Prop detailText: string = 'Node.js 运行时与手机宿主环境正在初始化...';
  @Link instantDraftText: string;

  onSkip: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onRetry: () => void = () => {};

  private videoController: VideoController = new VideoController();
  @State private videoStarted: boolean = false;

  aboutToDisappear(): void {
    try {
      this.videoController.stop();
    } catch (_err) {
      // ignore controller teardown errors
    }
  }

  private isLightTheme(): boolean {
    return this.preset === 'ink_whale';
  }

  private getVideoSource(): string | Resource {
    if (this.preset === 'custom' && this.customVideoPath.trim().length > 0) {
      const p = this.customVideoPath.trim();
      return p.startsWith('file://') ? p : `file://${p}`;
    }
    if (this.preset === 'blue_whale') {
      return $rawfile('splash_blue_whale.mp4');
    }
    return $rawfile('splash_ink_whale.mp4');
  }

  private getPosterResource(): Resource | undefined {
    if (this.preset === 'custom') {
      return undefined;
    }
    if (this.preset === 'blue_whale') {
      return $r('app.media.splash_poster_blue');
    }
    return $r('app.media.splash_poster_ink');
  }

  private getBackdropColor(): string {
    return this.isLightTheme() ? '#FAF9F5' : '#050E1A';
  }

  private triggerSkip(): void {
    try {
      this.videoController.stop();
    } catch (_err) {}
    this.onSkip();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Instant first-frame poster prevents any black/white flash before hardware decoder outputs frame 0
      if (this.getPosterResource() !== undefined) {
        Image(this.getPosterResource() as Resource)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      }

      // Fullscreen splash video
      Video({
        src: this.getVideoSource(),
        previewUri: this.getPosterResource(),
        controller: this.videoController
      })
        .width('100%')
        .height('100%')
        .muted(this.muted)
        .autoPlay(true)
        .controls(false)
        .loop(true)
        .objectFit(ImageFit.Cover)
        .onPrepared(() => {
          try {
            this.videoController.start();
          } catch (_err) {
            // autoPlay already active
          }
        })
        .onStart(() => {
          this.videoStarted = true;
        })
        .onError(() => {
          this.videoStarted = false;
        })

      // Subtle top & bottom vignettes adapted to light (ink) vs dark (blue/custom) video palette
      Column() {
        Row()
          .width('100%')
          .height(112)
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: this.isLightTheme()
              ? [
                  ['#99FAF9F5', 0.0],
                  ['#00FAF9F5', 1.0]
                ]
              : [
                  ['#99050E1A', 0.0],
                  ['#00050E1A', 1.0]
                ]
          })

        Blank()

        Row()
          .width('100%')
          .height(220)
          .linearGradient({
            direction: GradientDirection.Top,
            colors: this.isLightTheme()
              ? [
                  ['#F0FAF9F5', 0.0],
                  ['#80FAF9F5', 0.55],
                  ['#00FAF9F5', 1.0]
                ]
              : [
                  ['#EB040C18', 0.0],
                  ['#80040C18', 0.55],
                  ['#00040C18', 1.0]
                ]
          })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)

      // Foreground HUD: minimal top bar + prominent Skip button + bottom status & draft input
      Column() {
        Row() {
          Row({ space: 8 }) {
            Circle({ width: 9, height: 9 })
              .fill(this.dshEnginePort > 0 ? '#10b981' : (this.isLightTheme() ? '#0284c7' : '#38bdf8'))
              .shadow({
                radius: 8,
                color: this.dshEnginePort > 0 ? '#8010b981' : '#8038bdf8'
              })
            Text('Swai')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.isLightTheme() ? '#0f172a' : '#f8fafc')
            if (this.previewMode) {
              Text('· 启动动画预览')
                .fontSize(13)
                .fontColor(this.isLightTheme() ? '#99334155' : '#b3cbd5e1')
            }
          }
          .layoutWeight(1)

          Row({ space: 8 }) {
            if (!this.previewMode) {
              Button('设置', { type: ButtonType.Normal })
                .fontSize(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .borderRadius(14)
                .backgroundColor(this.isLightTheme() ? '#140f172a' : '#24ffffff')
                .border({ width: 0.6, color: this.isLightTheme() ? '#240f172a' : '#38ffffff' })
                .fontColor(this.isLightTheme() ? '#1e293b' : '#f1f5f9')
                .onClick(() => {
                  this.onOpenSettings();
                })

              Button('重试', { type: ButtonType.Normal })
                .fontSize(12)
                .height(28)
                .padding({ left: 10, right: 10 })
                .borderRadius(14)
                .backgroundColor(this.isLightTheme() ? '#0e0f172a' : '#18ffffff')
                .border({ width: 0.6, color: this.isLightTheme() ? '#1f0f172a' : '#28ffffff' })
                .fontColor(this.isLightTheme() ? '#475569' : '#cbd5e1')
                .onClick(() => {
                  this.onRetry();
                })
            }

            // Prominent Skip / Exit Preview capsule button
            Button(this.previewMode ? '退出预览' : '跳过', { type: ButtonType.Normal })
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(14)
              .backgroundColor(this.isLightTheme() ? '#cc0f172a' : '#40ffffff')
              .border({ width: 0.8, color: this.isLightTheme() ? '#e60f172a' : '#66ffffff' })
              .fontColor('#ffffff')
              .onClick(() => {
                this.triggerSkip();
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })

        Blank()

        if (!this.previewMode) {
          // Bottom live boot status + instant draft bar
          Column({ space: 12 }) {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color(this.isLightTheme() ? '#0f172a' : '#38bdf8')

                Text(this.statusText)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isLightTheme() ? '#0f172a' : '#f8fafc')
              }
              .justifyContent(FlexAlign.Center)

              Text(this.detailText)
                .fontSize(12)
                .fontColor(this.isLightTheme() ? '#cc475569' : '#bfcbd5e1')
                .textAlign(TextAlign.Center)
                .maxLines(2)
                .padding({ left: 16, right: 16 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)

            // Interactive bottom draft bar so user can type immediately while engine boots
            Column({ space: 6 }) {
              if (this.instantDraftText.trim().length > 0) {
                Text('草稿已暂存，界面就绪后将自动填入')
                  .fontSize(11)
                  .fontColor(this.isLightTheme() ? '#0284c7' : '#38bdf8')
                  .width('100%')
                  .padding({ left: 8 })
              }
              Row({ space: 8 }) {
                TextInput({
                  placeholder: '正在后台唤醒引擎，现在即可先输入想法...',
                  text: this.instantDraftText
                })
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor(this.isLightTheme() ? '#0f172a' : '#f8fafc')
                  .placeholderColor(this.isLightTheme() ? '#9964748b' : '#99cbd5e1')
                  .caretColor(this.isLightTheme() ? '#0284c7' : '#38bdf8')
                  .backgroundColor(this.isLightTheme() ? '#e6ffffff' : '#b30b172a')
                  .border({ width: 0.8, color: this.isLightTheme() ? '#330f172a' : '#4d38bdf8' })
                  .borderRadius(22)
                  .padding({ left: 16, right: 16 })
                  .onChange((val: string) => {
                    this.instantDraftText = val;
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding({ left: 14, right: 14, bottom: 18 })
          }
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.getBackdropColor())
  }
}
