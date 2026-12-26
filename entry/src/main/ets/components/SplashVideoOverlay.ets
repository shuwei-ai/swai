/*
 * SplashVideoOverlay: Fullscreen 3D video splash screen shown while DSH boots.
 *
 * Plays `rawfile/splash_intro.mp4` (trimmed from 10s onward) with an immediate
 * first-frame poster (`app.media.splash_poster`) underneath to eliminate black
 * frame flicker. Stops and unmounts immediately once `isDshReady` becomes true.
 */
@Component
export struct SplashVideoOverlay {
  @Prop dshEnginePort: number = 0;
  @Prop statusText: string = 'DeepSeek Harness 正在启动...';
  @Prop detailText: string = 'Node.js 运行时与手机宿主环境正在初始化...';
  @Link instantDraftText: string;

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

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Instant first-frame poster prevents any black flash before hardware decoder outputs frame 0
      Image($r('app.media.splash_poster'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)

      // Fullscreen muted splash video starting at 10s of the source clip
      Video({
        src: $rawfile('splash_intro.mp4'),
        previewUri: $r('app.media.splash_poster'),
        controller: this.videoController
      })
        .width('100%')
        .height('100%')
        .muted(true)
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
          // Keep poster visible gracefully if video decoder fails
          this.videoStarted = false;
        })

      // Subtle top & bottom vignettes so HUD text stays legible without covering the 3D subject
      Column() {
        Row()
          .width('100%')
          .height(116)
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [
              ['#99050E1A', 0.0],
              ['#00050E1A', 1.0]
            ]
          })

        Blank()

        Row()
          .width('100%')
          .height(230)
          .linearGradient({
            direction: GradientDirection.Top,
            colors: [
              ['#EB040C18', 0.0],
              ['#80040C18', 0.55],
              ['#00040C18', 1.0]
            ]
          })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)

      // Foreground HUD: minimal top bar + bottom status & instant draft input
      Column() {
        // Top transparent floating bar
        Row() {
          Row({ space: 8 }) {
            Circle({ width: 9, height: 9 })
              .fill(this.dshEnginePort > 0 ? '#34d399' : '#38bdf8')
              .shadow({
                radius: 8,
                color: this.dshEnginePort > 0 ? '#8034d399' : '#8038bdf8'
              })
            Text('Swai')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor('#f8fafc')
            Text('· DeepSeek Harness')
              .fontSize(13)
              .fontColor('#b3cbd5e1')
          }
          .layoutWeight(1)

          Row({ space: 8 }) {
            Button('设置', { type: ButtonType.Normal })
              .fontSize(12)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(14)
              .backgroundColor('#24ffffff')
              .border({ width: 0.6, color: '#38ffffff' })
              .fontColor('#f1f5f9')
              .onClick(() => {
                this.onOpenSettings();
              })

            Button('重试', { type: ButtonType.Normal })
              .fontSize(12)
              .height(28)
              .padding({ left: 12, right: 12 })
              .borderRadius(14)
              .backgroundColor('#18ffffff')
              .border({ width: 0.6, color: '#28ffffff' })
              .fontColor('#cbd5e1')
              .onClick(() => {
                this.onRetry();
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })

        Blank()

        // Bottom live boot status + instant draft bar
        Column({ space: 12 }) {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color('#38bdf8')

              Text(this.statusText)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#f8fafc')
            }
            .justifyContent(FlexAlign.Center)

            Text(this.detailText)
              .fontSize(12)
              .fontColor('#bfcbd5e1')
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
                .fontColor('#38bdf8')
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
                .fontColor('#f8fafc')
                .placeholderColor('#99cbd5e1')
                .caretColor('#38bdf8')
                .backgroundColor('#b30b172a')
                .border({ width: 0.8, color: '#4d38bdf8' })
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
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#050e1a')
  }
}
