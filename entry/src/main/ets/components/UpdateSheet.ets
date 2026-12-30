/*
 * UpdateSheet: Mika-inspired Bottom Sheet for Swai new version announcement.
 * Hosted via ArkUI native bindSheet, reusing MarkdownView for GitHub Release notes
 * and tailored with HarmonyOS NEXT HAP upgrade guidance.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import { AppReleaseInfo, formatFileSize } from '../service/AppUpdateManager';
import { MarkdownView } from '../agent/ui/MarkdownView';

@Component
export struct UpdateSheetContent {
  @Prop releaseTag: string = '';
  @Prop releaseVersion: string = '';
  @Prop releaseName: string = '';
  @Prop releaseBody: string = '';
  @Prop releaseDate: string = '';
  @Prop releaseHtmlUrl: string = '';
  @Prop hapDownloadUrl: string = '';
  @Prop hapAssetName: string = '';
  @Prop hapSizeBytes: number = 0;
  @Prop isPrerelease: boolean = false;
  @Prop currentVersion: string = '1.0.5';

  onDownload?: () => void = undefined;
  onCopyLink?: () => void = undefined;
  onOpenReleasePage?: () => void = undefined;
  onLater?: () => void = undefined;
  onSkipVersion?: () => void = undefined;

  private getDownloadButtonLabel(): string {
    const sizeText = formatFileSize(this.hapSizeBytes);
    if (this.hapDownloadUrl.length > 0) {
      return sizeText.length > 0 ? `下载更新 (${sizeText})` : '下载更新';
    }
    return '前往查看新版本';
  }

  private getSubtitleText(): string {
    const cur = `当前 v${this.currentVersion}`;
    if (this.releaseDate.length > 0) {
      return `${cur} · ${this.releaseDate} 发布`;
    }
    return cur;
  }

  private getDisplayNotes(): string {
    if (this.releaseBody && this.releaseBody.trim().length > 0) {
      return this.releaseBody.trim();
    }
    return '本次更新包含功能改进与稳定性修复，请前往 GitHub Release 页面查看完整变更说明。';
  }

  build() {
    Column() {
      // Header: Version Title + Current/Date Subtitle
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text(`发现新版本 ${this.releaseVersion || this.releaseTag}`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.isPrerelease) {
            Text('Beta')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.icon_emphasize'))
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor('rgba(10, 89, 247, 0.12)')
          }
        }
        .alignItems(VerticalAlign.Center)

        Text(this.getSubtitleText())
          .fontSize(13)
          .fontColor($r('sys.color.font_secondary'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 20, right: 20, top: 8, bottom: 14 })

      // Scrollable Markdown Release Notes Card
      Column() {
        Column() {
          Scroll() {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Text(this.releaseName && this.releaseName !== this.releaseTag
                  ? this.releaseName
                  : (this.releaseVersion || this.releaseTag))
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('sys.color.font_primary'))
                  .layoutWeight(1)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                if (this.releaseHtmlUrl.length > 0 && this.hapDownloadUrl.length > 0) {
                  Row({ space: 3 }) {
                    Text('发布页')
                      .fontSize(12)
                      .fontColor($r('sys.color.icon_emphasize'))
                    SymbolGlyph($r('sys.symbol.arrow_up_right'))
                      .fontSize(12)
                      .constraintSize({ minWidth: 12, minHeight: 12 })
                      .fontColor([$r('sys.color.icon_emphasize')])
                  }
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .backgroundColor('rgba(10, 89, 247, 0.08)')
                  .clickEffect({ level: ClickEffectLevel.LIGHT })
                  .onClick(() => {
                    if (this.onOpenReleasePage) {
                      this.onOpenReleasePage();
                    }
                  })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              MarkdownView({ content: this.getDisplayNotes() })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(16)
          }
          .width('100%')
          .constraintSize({ minHeight: 120, maxHeight: 310 })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width('100%')
        .backgroundColor($r('sys.color.background_secondary'))
        .borderRadius(18)
      }
      .width('100%')
      .padding({ left: 20, right: 20 })

      // Primary CTA + Copy Link Utility Button
      Row({ space: 10 }) {
        Button(this.getDownloadButtonLabel(), { type: ButtonType.Capsule, stateEffect: true })
          .layoutWeight(1)
          .height(48)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .backgroundColor($r('sys.color.icon_emphasize'))
          .fontColor($r('sys.color.font_on_primary'))
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onDownload) {
              this.onDownload();
            }
          })

        Button({ type: ButtonType.Circle, stateEffect: true }) {
          SymbolGlyph($r('sys.symbol.link'))
            .fontSize(19)
            .fontColor([$r('sys.color.icon_primary')])
        }
        .width(48)
        .height(48)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          if (this.onCopyLink) {
            this.onCopyLink();
          }
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18 })
      .alignItems(VerticalAlign.Center)

      // HarmonyOS NEXT Upgrade Guidance Note
      Text(this.hapAssetName.length > 0
        ? `下载 ${this.hapAssetName} 后，需使用个人调试证书重签名安装；源码用户也可执行 git pull && ./tools/install.sh 一键升级。`
        : '前往 GitHub Releases 获取最新 HAP 后使用调试证书重签名安装；源码用户也可执行 git pull && ./tools/install.sh 一键升级。')
        .fontSize(12)
        .fontColor($r('sys.color.font_secondary'))
        .lineHeight(18)
        .width('100%')
        .padding({ left: 22, right: 22, top: 12 })

      // Secondary Dismiss Actions: 以后再说 & 忽略此版本
      Row({ space: 24 }) {
        Text('以后再说')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_secondary'))
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(12)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onLater) {
              this.onLater();
            }
          })

        Text('忽略此版本')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
          .padding({ left: 10, right: 10, top: 10, bottom: 10 })
          .borderRadius(12)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onSkipVersion) {
              this.onSkipVersion();
            }
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 10, bottom: 26 })
    }
    .width('100%')
    .backgroundColor($r('sys.color.comp_background_list_card'))
  }
}

export function extractReleaseProps(release: AppReleaseInfo | null): AppReleaseInfo {
  if (release) {
    return release;
  }
  return {
    tagName: '',
    version: '',
    name: '',
    body: '',
    publishedAt: '',
    publishedDate: '',
    htmlUrl: '',
    hapDownloadUrl: '',
    hapAssetName: '',
    hapSizeBytes: 0,
    isPrerelease: false
  };
}
