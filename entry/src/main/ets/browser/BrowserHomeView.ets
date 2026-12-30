/*
 * BrowserHomeView: DSH-styled Native Browser Landing Page.
 * Uses HarmonyOS semantic colors (auto Light/Dark) and SymbolGlyph icons
 * to match DSH's clean, restrained visual language.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import promptAction from '@ohos.promptAction';
import { BrowserManager } from './BrowserManager';
import { BrowserPipState, FavoriteSiteItem, RecentPageItem } from './BrowserPipState';

@Component
export struct BrowserHomeView {
  @Prop showHeader: boolean = true;
  onBack?: () => void = undefined;
  onLaunchUrl?: (url: string) => void = undefined;

  @State private searchInput: string = '';
  @State private favoriteSites: FavoriteSiteItem[] = [];
  @State private recentPages: RecentPageItem[] = [];
  @State private isOrganizing: boolean = false;

  private pipState: BrowserPipState = BrowserPipState.getInstance();
  private browserManager: BrowserManager = BrowserManager.getInstance();
  private unsubscribe?: () => void = undefined;

  aboutToAppear(): void {
    this.refreshData();
    this.unsubscribe = this.pipState.subscribe(() => {
      this.refreshData();
    });
  }

  aboutToDisappear(): void {
    if (this.unsubscribe) {
      this.unsubscribe();
    }
  }

  private refreshData(): void {
    this.favoriteSites = [...this.pipState.favoriteSites];
    this.recentPages = [...this.pipState.recentPages];
  }

  private async handleGoUrl(targetUrl: string): Promise<void> {
    let url = targetUrl.trim();
    if (!url) {
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      if (url.includes('.') && !url.includes(' ')) {
        url = 'https://' + url;
      } else {
        url = `https://cn.bing.com/search?q=${encodeURIComponent(url)}`;
      }
    }
    this.pipState.addRecentPage(url, url);
    if (this.onLaunchUrl) {
      this.onLaunchUrl(url);
    } else {
      try {
        await this.browserManager.ensureControllerAttached(3000);
        this.browserManager.controller.loadUrl(url);
      } catch (_e) {}
    }
  }

  build() {
    Column() {
      // 1. DSH-style Clean Top Bar (hidden when embedded under unified shell top bar)
      if (this.showHeader) {
        Row() {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(18)
              .fontColor([$r('sys.color.icon_primary')])
          }
          .width(34)
          .height(34)
          .padding(0)
          .borderRadius(8)
          .backgroundColor(Color.Transparent)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onBack) {
              this.onBack();
            }
          })

          Text('浏览器')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
            .margin({ right: 34 })
        }
        .width('100%')
        .height(48)
        .padding({ left: 10, right: 10 })
        .border({ width: { bottom: 0.5 }, color: $r('sys.color.comp_divider') })
        .alignItems(VerticalAlign.Center)
      }

      // Scrollable Content
      Scroll() {
        Column({ space: 22 }) {
          // 2. Minimal Search & URL Bar
          Column({ space: 6 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(15)
                .fontColor([$r('sys.color.icon_tertiary')])
                .margin({ left: 12, right: 8 })

              TextInput({ text: this.searchInput, placeholder: '输入 HTTP(S) 地址或搜索内容' })
                .placeholderColor($r('sys.color.font_tertiary'))
                .placeholderFont({ size: 14 })
                .fontSize(14)
                .fontColor($r('sys.color.font_primary'))
                .backgroundColor(Color.Transparent)
                .layoutWeight(1)
                .height(42)
                .onChange((value: string) => {
                  this.searchInput = value;
                })
                .onSubmit(() => {
                  this.handleGoUrl(this.searchInput);
                })

              if (this.searchInput.length > 0) {
                Button({ type: ButtonType.Normal }) {
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(12)
                    .constraintSize({ minWidth: 12, minHeight: 12 })
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .width(26)
                .height(26)
                .padding(0)
                .borderRadius(7)
                .backgroundColor(Color.Transparent)
                .margin({ right: 6 })
                .onClick(() => {
                  this.searchInput = '';
                })
              }
            }
            .width('100%')
            .height(42)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .borderRadius(10)
            .border({ width: 0.5, color: $r('sys.color.comp_divider') })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14 })

          // 3. Favorite Sites Section (常用网站)
          Column({ space: 14 }) {
            Row() {
              Text('常用网站')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_tertiary'))

              Blank()

              Text(this.isOrganizing ? '完成' : '整理')
                .fontSize(12)
                .fontColor($r('sys.color.icon_emphasize'))
                .onClick(() => {
                  this.isOrganizing = !this.isOrganizing;
                })
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
              ForEach(this.favoriteSites, (site: FavoriteSiteItem) => {
                Column({ space: 8 }) {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    Column() {
                      Text(site.iconText)
                        .fontSize(17)
                        .fontWeight(FontWeight.Medium)
                        .fontColor('#ffffff')
                    }
                    .width(50)
                    .height(50)
                    .backgroundColor(site.iconBgColor)
                    .borderRadius(14)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)

                    if (this.isOrganizing) {
                      Button({ type: ButtonType.Circle }) {
                        SymbolGlyph($r('sys.symbol.xmark'))
                          .fontSize(12)
                          .constraintSize({ minWidth: 12, minHeight: 12 })
                          .fontColor(['#ffffff'])
                      }
                      .width(18)
                      .height(18)
                      .padding(0)
                      .backgroundColor($r('sys.color.alert'))
                      .offset({ x: 4, y: -4 })
                      .onClick(() => {
                        this.pipState.favoriteSites = this.pipState.favoriteSites.filter(s => s.id !== site.id);
                        this.refreshData();
                      })
                    }
                  }

                  Text(site.title)
                    .fontSize(11)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textAlign(TextAlign.Center)
                    .width(68)
                }
                .width('25%')
                .alignItems(HorizontalAlign.Center)
                .margin({ bottom: 12 })
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  if (!this.isOrganizing) {
                    this.handleGoUrl(site.url);
                  }
                })
              }, (site: FavoriteSiteItem) => site.id)

              // Add Site Button
              Column({ space: 8 }) {
                Column() {
                  SymbolGlyph($r('sys.symbol.plus'))
                    .fontSize(18)
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .width(50)
                .height(50)
                .backgroundColor($r('sys.color.comp_background_tertiary'))
                .borderRadius(14)
                .border({ width: 0.5, color: $r('sys.color.comp_divider'), style: BorderStyle.Dashed })
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)

                Text('添加')
                  .fontSize(11)
                  .fontColor($r('sys.color.font_tertiary'))
                  .textAlign(TextAlign.Center)
                  .width(68)
              }
              .width('25%')
              .alignItems(HorizontalAlign.Center)
              .margin({ bottom: 12 })
              .onClick(() => {
                promptAction.showToast({ message: '快捷添加网站功能即将上线', duration: 1500 });
              })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          // 4. Recent Pages Section (最近打开)
          Column({ space: 10 }) {
            Row() {
              Text('最近打开')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_tertiary'))

              Blank()

              if (this.recentPages.length > 0) {
                Text('清除')
                  .fontSize(12)
                  .fontColor($r('sys.color.icon_emphasize'))
                  .onClick(() => {
                    this.pipState.clearRecentPages();
                  })
              }
            }
            .width('100%')

            if (this.recentPages.length === 0) {
              Column() {
                Text('暂无最近打开的网页')
                  .fontSize(12)
                  .fontColor($r('sys.color.font_tertiary'))
              }
              .width('100%')
              .padding({ top: 20, bottom: 20 })
              .alignItems(HorizontalAlign.Center)
            } else {
              Column({ space: 6 }) {
                ForEach(this.recentPages, (item: RecentPageItem) => {
                  Row({ space: 10 }) {
                    Column() {
                      SymbolGlyph($r('sys.symbol.compass'))
                        .fontSize(16)
                        .fontColor([$r('sys.color.icon_secondary')])
                    }
                    .width(34)
                    .height(34)
                    .backgroundColor($r('sys.color.comp_background_tertiary'))
                    .borderRadius(8)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)

                    Column({ space: 2 }) {
                      Text(item.title)
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('sys.color.font_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      Text(item.url)
                        .fontSize(11)
                        .fontColor($r('sys.color.font_tertiary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Text(item.timeLabel)
                      .fontSize(11)
                      .fontColor($r('sys.color.font_tertiary'))
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                  .backgroundColor($r('sys.color.comp_background_list_card'))
                  .borderRadius(10)
                  .border({ width: 0.5, color: $r('sys.color.comp_divider') })
                  .clickEffect({ level: ClickEffectLevel.LIGHT })
                  .onClick(() => {
                    this.handleGoUrl(item.url);
                  })
                }, (item: RecentPageItem) => item.id)
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 24 })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.background_primary'))
  }
}
