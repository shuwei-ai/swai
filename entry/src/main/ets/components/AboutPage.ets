/*
 * AboutPage: Full-screen "关于 Swai" & "更新记录" (Changelog) view.
 * Follows Swai's HarmonyOS NEXT native grey-surface + white-card architecture
 * and Mika's calm, 3-tier update experience (status card -> changelog -> update sheet).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import hilog from '@ohos.hilog';
import pasteboard from '@ohos.pasteboard';
import { common, Want } from '@kit.AbilityKit';
import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { buildFullScreenPageTransition } from '../common/PageTransitions';
import {
  AppReleaseInfo,
  AppUpdateManager,
  AppUpdateStatus,
  compareVersions,
  SWAI_ISSUES_URL,
  SWAI_REPO_URL,
  SWAI_WEBSITE_URL
} from '../service/AppUpdateManager';
import { MarkdownView } from '../agent/ui/MarkdownView';
import { extractReleaseProps, UpdateSheetContent } from './UpdateSheet';

const DOMAIN: number = 0x3F00;
const TAG: string = 'AboutPage';

@Component
export struct AboutPage {
  @Prop @Watch('onOpenChanged') isOpen: boolean = false;
  @Prop debugSummaryText: string = '状态未知';
  @Prop debugPort: number = 0;
  @Prop dshReady: boolean = false;

  @StorageProp('appUpdateCurrentVersion') currentVersion: string = '1.0.5';
  @StorageProp('appUpdateCurrentVersionCode') currentVersionCode: number = 1000005;
  @StorageProp('appUpdateStatus') updateStatus: AppUpdateStatus = 'idle';
  @StorageProp('appUpdateHasUpdate') hasUpdate: boolean = false;
  @StorageProp('appUpdateLatestVersion') latestVersion: string = '';
  @StorageProp('appUpdateLastError') lastError: string = '';
  @StorageProp('appUpdateRevision') @Watch('onRevisionChange') updateRevision: number = 0;

  @State private showUpdateSheet: boolean = false;
  @State private showChangelog: boolean = false;
  @State private showFeedbackMenu: boolean = false;
  @State private latestRelease: AppReleaseInfo | null = null;
  @State private releases: AppReleaseInfo[] = [];
  @State private releasesLoading: boolean = false;
  @State private releasesError: string = '';

  onClose?: () => void = undefined;

  aboutToAppear(): void {
    this.syncFromManager();
  }

  onOpenChanged(): void {
    if (this.isOpen) {
      this.showChangelog = false;
      this.showFeedbackMenu = false;
      this.syncFromManager();
      if (this.updateStatus === 'idle') {
        AppUpdateManager.getInstance().checkForUpdates(false).catch(() => {});
      }
    } else {
      this.showUpdateSheet = false;
      this.showChangelog = false;
      this.showFeedbackMenu = false;
    }
  }

  onRevisionChange(): void {
    this.syncFromManager();
  }

  private syncFromManager(): void {
    const mgr = AppUpdateManager.getInstance();
    this.latestRelease = mgr.getLatestRelease();
    this.releases = [...mgr.getReleases()];
    this.releasesLoading = mgr.isReleasesLoading();
    this.releasesError = mgr.getReleasesError();
  }

  private showToast(message: string, duration: number = 1800): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: duration });
    } catch (_err) {
      // Ignore toast display error if UIContext is detached
    }
  }

  private openExternalUrl(url: string): void {
    if (!url || url.length === 0) {
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!ctx) {
      hilog.warn(DOMAIN, TAG, 'openExternalUrl: host context unavailable');
      return;
    }
    ctx.openLink(url, { appLinkingOnly: false }).catch((openErr: Object) => {
      hilog.warn(DOMAIN, TAG, 'openLink failed, falling back to startAbility: %{public}s', JSON.stringify(openErr));
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      ctx.startAbility(want).catch((startErr: Object) => {
        hilog.warn(DOMAIN, TAG, 'startAbility failed: %{public}s', JSON.stringify(startErr));
        this.showToast('无法打开外部浏览器', 1800);
      });
    });
  }

  private copyText(text: string, successToast: string): void {
    try {
      const pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(pasteData).then(() => {
        this.showToast(successToast, 1800);
      }).catch(() => {
        this.showToast('复制失败', 1500);
      });
    } catch (_err) {
      this.showToast('复制失败', 1500);
    }
  }

  private copyDiagnostics(): void {
    const diag = AppUpdateManager.getInstance().buildDiagnosticInfo(
      this.debugSummaryText,
      this.debugPort,
      this.dshReady
    );
    this.copyText(diag, '已复制诊断信息到剪贴板');
  }

  private async handleCheckUpdateClick(): Promise<void> {
    if (this.updateStatus === 'checking') {
      return;
    }
    if (this.hasUpdate && this.latestRelease !== null) {
      this.showUpdateSheet = true;
      return;
    }
    const foundUpdate = await AppUpdateManager.getInstance().checkForUpdates(true);
    this.syncFromManager();
    if (foundUpdate && this.latestRelease !== null) {
      this.showUpdateSheet = true;
    } else if (this.updateStatus === 'up_to_date') {
      this.showToast(`当前已是最新版本 v${this.currentVersion}`, 1800);
    } else if (this.updateStatus === 'error') {
      this.showToast(this.lastError || '检查更新失败，请稍后重试', 2000);
    }
  }

  private openChangelogView(): void {
    this.showChangelog = true;
    AppUpdateManager.getInstance().fetchReleaseHistory(false).catch(() => {});
  }

  private getCheckUpdateSubtitle(): string {
    if (this.updateStatus === 'checking') {
      return '正在检查更新...';
    }
    if (this.hasUpdate) {
      return '有新版本';
    }
    if (this.updateStatus === 'up_to_date') {
      return '已是最新版本';
    }
    if (this.updateStatus === 'error') {
      return this.lastError.length > 0 ? this.lastError : '检查失败，点击重试';
    }
    return '点击检查 GitHub 最新版本';
  }

  @Builder
  FeedbackMenu() {
    Menu() {
      MenuItem({ content: '问题反馈与诊断' })
        .contentFont({ size: 13, weight: FontWeight.Medium })
        .contentFontColor($r('sys.color.font_secondary'))
        .enabled(false)

      MenuItem({
        content: '复制诊断信息',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.doc_plaintext'))
          .fontColor([$r('sys.color.icon_primary')])
      })
        .contentFont({ size: 15 })
        .contentFontColor($r('sys.color.font_primary'))
        .onClick(() => {
          this.showFeedbackMenu = false;
          this.copyDiagnostics();
        })

      MenuItem({
        content: '复制诊断并提 Issue',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.square_and_pencil'))
          .fontColor([$r('sys.color.icon_emphasize')])
      })
        .contentFont({ size: 15 })
        .contentFontColor($r('sys.color.icon_emphasize'))
        .onClick(() => {
          this.showFeedbackMenu = false;
          this.copyDiagnostics();
          this.openExternalUrl(SWAI_ISSUES_URL);
        })

      MenuItem({
        content: '前往 GitHub Issues',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.arrow_up_right'))
          .fontColor([$r('sys.color.icon_primary')])
      })
        .contentFont({ size: 15 })
        .contentFontColor($r('sys.color.font_primary'))
        .onClick(() => {
          this.showFeedbackMenu = false;
          this.openExternalUrl(SWAI_ISSUES_URL);
        })
    }
    .menuItemDivider({
      color: $r('sys.color.comp_divider'),
      strokeWidth: LengthMetrics.vp(0.5),
      startMargin: LengthMetrics.vp(12),
      endMargin: LengthMetrics.vp(12)
    })
    .borderRadius(20)
  }

  @Builder
  UpdateSheetBuilder() {
    UpdateSheetContent({
      releaseTag: extractReleaseProps(this.latestRelease).tagName,
      releaseVersion: extractReleaseProps(this.latestRelease).version,
      releaseName: extractReleaseProps(this.latestRelease).name,
      releaseBody: extractReleaseProps(this.latestRelease).body,
      releaseDate: extractReleaseProps(this.latestRelease).publishedDate,
      releaseHtmlUrl: extractReleaseProps(this.latestRelease).htmlUrl,
      hapDownloadUrl: extractReleaseProps(this.latestRelease).hapDownloadUrl,
      hapAssetName: extractReleaseProps(this.latestRelease).hapAssetName,
      hapSizeBytes: extractReleaseProps(this.latestRelease).hapSizeBytes,
      isPrerelease: extractReleaseProps(this.latestRelease).isPrerelease,
      currentVersion: this.currentVersion,
      onDownload: () => {
        const rel = extractReleaseProps(this.latestRelease);
        const targetUrl = rel.hapDownloadUrl.length > 0 ? rel.hapDownloadUrl : rel.htmlUrl;
        this.showUpdateSheet = false;
        this.openExternalUrl(targetUrl);
      },
      onCopyLink: () => {
        const rel = extractReleaseProps(this.latestRelease);
        const targetUrl = rel.hapDownloadUrl.length > 0 ? rel.hapDownloadUrl : rel.htmlUrl;
        if (targetUrl.length > 0) {
          this.copyText(targetUrl, '已复制下载链接');
        }
      },
      onOpenReleasePage: () => {
        const rel = extractReleaseProps(this.latestRelease);
        this.showUpdateSheet = false;
        this.openExternalUrl(rel.htmlUrl);
      },
      onLater: () => {
        AppUpdateManager.getInstance().dismissBadgeForCurrentUpdate();
        this.showUpdateSheet = false;
      },
      onSkipVersion: () => {
        const rel = extractReleaseProps(this.latestRelease);
        if (rel.version.length > 0) {
          AppUpdateManager.getInstance().skipVersion(rel.version);
          this.showToast(`已忽略 v${rel.version} 的入口提醒`, 1800);
        }
        this.showUpdateSheet = false;
      }
    })
  }

  @Builder
  IconBadge(icon: Resource) {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([$r('sys.color.icon_primary')])
    }
    .width(36)
    .height(36)
    .borderRadius(10)
    .backgroundColor($r('sys.color.comp_background_tertiary'))
  }

  @Builder
  AboutMainBody() {
    Scroll() {
      Column({ space: 14 }) {
        // Brand Identity Block
        Column({ space: 6 }) {
          Image($r('app.media.startIcon'))
            .width(68)
            .height(68)
            .borderRadius(18)
            .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.08)', offsetY: 4 })

          Text('Swai')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .margin({ top: 6 })

          Text('鸿蒙端侧个人智能体助理，替你把事办成')
            .fontSize(13)
            .fontColor($r('sys.color.font_secondary'))

          Row({ space: 6 }) {
            Text(`版本 ${this.currentVersion}`)
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))

            Text('HarmonyOS')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.icon_emphasize'))
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor('rgba(10, 89, 247, 0.10)')

            Text(`· 构建 ${this.currentVersionCode}`)
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
          }
          .alignItems(VerticalAlign.Center)
          .margin({ top: 2 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 12, bottom: 8 })

        // Card 1: Check Update + Changelog (Mika signature card)
        Column() {
          // Row 1: Check Update
          Row({ space: 12 }) {
            this.IconBadge($r('sys.symbol.arrow_clockwise'))

            Column({ space: 2 }) {
              Text('检查更新')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Text(this.getCheckUpdateSubtitle())
                .fontSize(12)
                .fontColor(this.updateStatus === 'error' ? $r('sys.color.alert') : $r('sys.color.font_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (this.updateStatus === 'checking') {
              LoadingProgress()
                .width(18)
                .height(18)
                .color($r('sys.color.icon_emphasize'))
            } else if (this.hasUpdate && this.latestVersion.length > 0) {
              Row({ space: 6 }) {
                Circle({ width: 7, height: 7 })
                  .fill($r('sys.color.alert'))
                Text(`${this.latestVersion} 可更新`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('sys.color.icon_emphasize'))
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(16)
                  .fontColor([$r('sys.color.icon_tertiary')])
              }
              .alignItems(VerticalAlign.Center)
            } else {
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([$r('sys.color.icon_tertiary')])
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.handleCheckUpdateClick();
          })

          Divider()
            .color($r('sys.color.comp_divider'))
            .strokeWidth(0.5)
            .margin({ left: 62, right: 14 })

          // Row 2: Changelog
          Row({ space: 12 }) {
            this.IconBadge($r('sys.symbol.list_bullet'))

            Column({ space: 2 }) {
              Text('更新记录')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Text('每个版本改了什么')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(16)
              .fontColor([$r('sys.color.icon_tertiary')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.openChangelogView();
          })
        }
        .width('100%')
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        // Card 2: Feedback & Diagnostics
        Column() {
          Row({ space: 12 }) {
            this.IconBadge($r('sys.symbol.exclamationmark_circle'))

            Column({ space: 2 }) {
              Text('反馈问题')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Text('GitHub 提问题 · 复制诊断信息')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(16)
              .fontColor([$r('sys.color.icon_tertiary')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .bindMenu(this.showFeedbackMenu, this.FeedbackMenu(), {
            placement: Placement.BottomRight,
            onDisappear: () => {
              this.showFeedbackMenu = false;
            }
          })
          .onClick(() => {
            this.showFeedbackMenu = true;
          })
        }
        .width('100%')
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        // Card 3: Open-Source Repo & Website / Guide
        Column() {
          Row({ space: 12 }) {
            this.IconBadge($r('sys.symbol.code'))

            Column({ space: 2 }) {
              Text('开源仓库')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Text('github.com/shuwei-ai/swai · 欢迎点星')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(15)
              .fontColor([$r('sys.color.icon_tertiary')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.openExternalUrl(SWAI_REPO_URL);
          })

          Divider()
            .color($r('sys.color.comp_divider'))
            .strokeWidth(0.5)
            .margin({ left: 62, right: 14 })

          Row({ space: 12 }) {
            this.IconBadge($r('sys.symbol.book_pages'))

            Column({ space: 2 }) {
              Text('产品官网与使用指南')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Text('上手指南 · 无线调试配置与案例演示')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(15)
              .fontColor([$r('sys.color.icon_tertiary')])
          }
          .width('100%')
          .constraintSize({ minHeight: 62 })
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.openExternalUrl(SWAI_WEBSITE_URL);
          })
        }
        .width('100%')
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        // Privacy Assurance Banner
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.checkmark_shield'))
            .fontSize(18)
            .fontColor([$r('sys.color.confirm')])
            .margin({ top: 2 })

          Text('你发给 Swai 的对话、屏幕内容与工作区文件仅保留在设备本地，并直接发送给你配置的模型服务商。Swai 没有自己的数据收集服务器；检查更新时仅访问 GitHub Releases。')
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
            .lineHeight(19)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .backgroundColor('rgba(15, 118, 110, 0.08)')
        .borderRadius(16)

        // License & Attribution Footer
        Column({ space: 4 }) {
          Row({ space: 4 }) {
            Text('基于')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
            Text('Apache-2.0 开源许可')
              .fontSize(12)
              .fontColor($r('sys.color.icon_emphasize'))
              .onClick(() => {
                this.openExternalUrl(`${SWAI_REPO_URL}/blob/main/LICENSE`);
              })
            Text('发布')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
          }
          .justifyContent(FlexAlign.Center)

          Text('由 枢维智能 开发 · © 2026')
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 8, bottom: 28 })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  ChangelogSubView() {
    Column() {
      if (this.releasesLoading && this.releases.length === 0) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(34)
            .height(34)
            .color($r('sys.color.icon_emphasize'))
          Text('正在加载更新记录...')
            .fontSize(14)
            .fontColor($r('sys.color.font_secondary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.releasesError.length > 0 && this.releases.length === 0) {
        Column({ space: 12 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
            .fontSize(36)
            .fontColor([$r('sys.color.icon_tertiary')])
          Text(this.releasesError)
            .fontSize(14)
            .fontColor($r('sys.color.font_secondary'))
          Button('重试', { type: ButtonType.Capsule, stateEffect: true })
            .height(36)
            .padding({ left: 22, right: 22 })
            .fontSize(14)
            .backgroundColor($r('sys.color.icon_emphasize'))
            .fontColor($r('sys.color.font_on_primary'))
            .onClick(() => {
              AppUpdateManager.getInstance().fetchReleaseHistory(true).catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.releases.length === 0) {
        Column({ space: 8 }) {
          Text('暂无更新记录')
            .fontSize(14)
            .fontColor($r('sys.color.font_secondary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ space: 12 }) {
          ForEach(this.releases, (rel: AppReleaseInfo, idx: number) => {
            ListItem() {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Text(rel.tagName)
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('sys.color.font_primary'))

                  if (compareVersions(rel.version, this.currentVersion) === 0) {
                    Text('当前版本')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('sys.color.confirm'))
                      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor('rgba(15, 118, 110, 0.12)')
                  } else if (idx === 0 && compareVersions(rel.version, this.currentVersion) > 0) {
                    Text('可更新')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('sys.color.icon_emphasize'))
                      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor('rgba(10, 89, 247, 0.12)')
                  }

                  if (rel.isPrerelease) {
                    Text('Beta')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('sys.color.warning'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor('rgba(234, 179, 8, 0.14)')
                  }

                  Blank()

                  if (rel.publishedDate.length > 0) {
                    Text(rel.publishedDate)
                      .fontSize(12)
                      .fontColor($r('sys.color.font_tertiary'))
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (rel.name.length > 0 && rel.name !== rel.tagName) {
                  Text(rel.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.font_primary'))
                    .width('100%')
                }

                MarkdownView({
                  content: rel.body.length > 0 ? rel.body : '本次发布包含功能改进与问题修复。'
                })

                Row() {
                  Blank()
                  Row({ space: 4 }) {
                    Text(compareVersions(rel.version, this.currentVersion) > 0 ? '下载 / 查看发布页' : '查看 GitHub Release')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('sys.color.icon_emphasize'))
                    SymbolGlyph($r('sys.symbol.arrow_up_right'))
                      .fontSize(12)
                      .constraintSize({ minWidth: 12, minHeight: 12 })
                      .fontColor([$r('sys.color.icon_emphasize')])
                  }
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(10)
                  .backgroundColor('rgba(10, 89, 247, 0.08)')
                  .clickEffect({ level: ClickEffectLevel.LIGHT })
                  .onClick(() => {
                    this.openExternalUrl(rel.htmlUrl);
                  })
                }
                .width('100%')
                .margin({ top: 2 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding(16)
              .backgroundColor($r('sys.color.comp_background_list_card'))
              .borderRadius(20)
            }
          }, (rel: AppReleaseInfo) => rel.tagName)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 6, bottom: 24 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .layoutWeight(1)
    .width('100%')
  }

  build() {
    if (this.isOpen) {
      Column() {
        // Top Navigation Bar (Native HarmonyOS back chevron + centered title)
        Stack({ alignContent: Alignment.Center }) {
          Row() {
            Button({ type: ButtonType.Circle, stateEffect: true }) {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(20)
                .fontColor([$r('sys.color.icon_primary')])
            }
            .width(38)
            .height(38)
            .backgroundColor(Color.Transparent)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              if (this.showChangelog) {
                this.showChangelog = false;
              } else if (this.onClose) {
                this.onClose();
              }
            })

            Blank()

            if (this.showChangelog) {
              Button({ type: ButtonType.Circle, stateEffect: true }) {
                if (this.releasesLoading) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                    .color($r('sys.color.icon_emphasize'))
                } else {
                  SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                    .fontSize(18)
                    .fontColor([$r('sys.color.icon_primary')])
                }
              }
              .width(38)
              .height(38)
              .backgroundColor(Color.Transparent)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                if (!this.releasesLoading) {
                  AppUpdateManager.getInstance().fetchReleaseHistory(true).catch(() => {});
                }
              })
            } else {
              Blank().width(38)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.showChangelog ? '更新记录' : '关于 Swai')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
        }
        .width('100%')
        .height(48)
        .padding({ left: 10, right: 10 })

        if (this.showChangelog) {
          this.ChangelogSubView()
        } else {
          this.AboutMainBody()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('sys.color.background_secondary'))
      .bindSheet($$this.showUpdateSheet, this.UpdateSheetBuilder(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        backgroundColor: $r('sys.color.comp_background_list_card'),
        onDisappear: () => {
          this.showUpdateSheet = false;
        }
      })
      .transition(buildFullScreenPageTransition())
    }
  }
}
