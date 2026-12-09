/*
 * RemoteSshPage: Full-screen HarmonyOS multi-host SSH server manager.
 * Follows the unified Swai full-screen settings page language (grey surface + white 20vp cards +
 * 48vp native top navigation bar, matching SideDrawer / AboutPage / DeveloperDebugGuide).
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import {
  AgentConfigStore,
  generateRemoteServerId
} from '../agent/AgentConfigStore';
import { RemoteBashTool } from '../agent/tools/RemoteBashTool';
import { RemoteServerConfig } from '../agent/types';

export class RemoteSshPageController {
  private backPressHandler?: () => boolean = undefined;

  attach(handler: () => boolean): void {
    this.backPressHandler = handler;
  }

  detach(): void {
    this.backPressHandler = undefined;
  }

  handleBackPress(): boolean {
    if (this.backPressHandler) {
      return this.backPressHandler();
    }
    return false;
  }
}

@Component
export struct RemoteSshPage {
  @Prop @Watch('onOpenChange') isOpen: boolean = false;

  @State private viewMode: 'list' | 'edit' = 'list';
  @State private servers: RemoteServerConfig[] = [];
  @State private defaultServerId: string = '';

  // List-mode inline test & delete confirmation states
  @State private testingServerId: string = '';
  @State private lastTestServerId: string = '';
  @State private lastTestOk: boolean = false;
  @State private lastTestMessage: string = '';
  @State private pendingDeleteId: string = '';

  // Edit-mode form states
  @State private isNewServer: boolean = true;
  @State private editId: string = '';
  @State private editName: string = '';
  @State private editDescription: string = '';
  @State private editEnabled: boolean = true;
  @State private editHost: string = '';
  @State private editPort: string = '22';
  @State private editUser: string = '';
  @State private editPassword: string = '';
  @State private editWorkDir: string = '';
  @State private editPrivateKeyPem: string = '';
  @State private editFingerprint: string = '';
  @State private editMakeDefault: boolean = false;
  @State private showAdvancedAuth: boolean = false;
  @State private formTesting: boolean = false;
  @State private formTestOk: boolean = false;
  @State private formTestResult: string = '';

  controller?: RemoteSshPageController = undefined;
  onClose?: () => void = undefined;

  aboutToAppear(): void {
    if (this.controller) {
      this.controller.attach((): boolean => this.handleBackPress());
    }
    this.syncStore();
  }

  aboutToDisappear(): void {
    if (this.controller) {
      this.controller.detach();
    }
  }

  private handleBackPress(): boolean {
    if (!this.isOpen) {
      return false;
    }
    if (this.viewMode === 'edit') {
      this.viewMode = 'list';
      this.formTestResult = '';
      return true;
    }
    if (this.onClose) {
      this.onClose();
      return true;
    }
    return false;
  }

  onOpenChange(): void {
    if (this.isOpen) {
      this.viewMode = 'list';
      this.pendingDeleteId = '';
      this.syncStore();
    }
  }

  private syncStore(): void {
    this.refreshFromStore();
    const store = AgentConfigStore.getInstance();
    if (!store.isLoaded()) {
      try {
        const ctx = getContext(this) as common.Context;
        store.ensureLoaded(ctx).then(() => {
          this.refreshFromStore();
        }).catch(() => {});
      } catch (_err) {}
    }
  }

  private refreshFromStore(): void {
    const state = AgentConfigStore.getInstance().getStoreState();
    this.servers = state.servers;
    this.defaultServerId = state.defaultServerId;
  }

  private hasHiShPreset(): boolean {
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].host === '127.0.0.1' && this.servers[i].port === 2222) {
        return true;
      }
    }
    return false;
  }

  private getEnabledCount(): number {
    let count = 0;
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].enabled) {
        count += 1;
      }
    }
    return count;
  }

  private getAuthBadgeLabel(srv: RemoteServerConfig): string {
    const mode = RemoteBashTool.getAuthMode(srv);
    if (mode === 'password+key') {
      return '密码+密钥';
    }
    if (mode === 'key') {
      return '私钥';
    }
    if (mode === 'password') {
      return '密码';
    }
    return '未设凭据';
  }

  private openAddForm(prefillHiSh: boolean): void {
    this.isNewServer = true;
    this.editId = generateRemoteServerId();
    this.editEnabled = true;
    this.editMakeDefault = this.servers.length === 0;
    this.editPrivateKeyPem = '';
    this.editFingerprint = '';
    this.showAdvancedAuth = false;
    this.formTesting = false;
    this.formTestOk = false;
    this.formTestResult = '';
    this.pendingDeleteId = '';

    if (prefillHiSh) {
      this.editName = 'HiSH 本地 Linux';
      this.editDescription = '本机 HiSH Linux 环境';
      this.editHost = '127.0.0.1';
      this.editPort = '2222';
      this.editUser = 'root';
      this.editPassword = 'swai123';
      this.editWorkDir = '/root';
    } else {
      this.editName = '';
      this.editDescription = '';
      this.editHost = '';
      this.editPort = '22';
      this.editUser = '';
      this.editPassword = '';
      this.editWorkDir = '';
    }
    this.viewMode = 'edit';
  }

  private openEditForm(srv: RemoteServerConfig): void {
    this.isNewServer = false;
    this.editId = srv.id;
    this.editName = srv.name;
    this.editDescription = srv.description;
    this.editEnabled = srv.enabled;
    this.editHost = srv.host;
    this.editPort = srv.port > 0 ? `${srv.port}` : '22';
    this.editUser = srv.username;
    this.editPassword = srv.password;
    this.editWorkDir = srv.defaultWorkDir;
    this.editPrivateKeyPem = srv.privateKeyPem;
    this.editFingerprint = srv.expectedFingerprint;
    this.editMakeDefault = srv.id === this.defaultServerId;
    this.showAdvancedAuth = srv.privateKeyPem.trim().length > 0 || srv.expectedFingerprint.trim().length > 0;
    this.formTesting = false;
    this.formTestOk = false;
    this.formTestResult = '';
    this.pendingDeleteId = '';
    this.viewMode = 'edit';
  }

  private buildDraftConfig(): RemoteServerConfig {
    const parsedPort = parseInt(this.editPort.trim(), 10);
    const safePort = !Number.isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535 ? parsedPort : 22;
    const host = this.editHost.trim();
    const rawName = this.editName.trim();
    return {
      id: this.editId.trim().length > 0 ? this.editId.trim() : generateRemoteServerId(),
      name: rawName.length > 0 ? rawName : host,
      description: this.editDescription.trim(),
      enabled: this.editEnabled,
      host: host,
      port: safePort,
      username: this.editUser.trim(),
      password: this.editPassword,
      privateKeyPem: this.editPrivateKeyPem,
      defaultWorkDir: this.editWorkDir.trim(),
      expectedFingerprint: this.editFingerprint.trim()
    };
  }

  private async testDraftConnection(): Promise<void> {
    const cfg = this.buildDraftConfig();
    if (!cfg.host || !cfg.username || (!cfg.password && !cfg.privateKeyPem.trim())) {
      this.formTestOk = false;
      this.formTestResult = '请先填写 Host、用户名以及密码或 PEM 私钥';
      return;
    }
    this.formTesting = true;
    this.formTestOk = false;
    this.formTestResult = '正在连接...';
    try {
      const res = await RemoteBashTool.testConnection(cfg);
      if (res.ok) {
        const line = (res.output ?? '').trim().split('\n')[0] || '连接成功';
        this.formTestOk = true;
        this.formTestResult = `连接成功: ${line}`;
      } else {
        this.formTestOk = false;
        this.formTestResult = `连接失败: ${res.error || 'Exit ' + res.exitCode}`;
      }
    } catch (err) {
      this.formTestOk = false;
      this.formTestResult = `连接异常: ${err}`;
    } finally {
      this.formTesting = false;
    }
  }

  private async saveDraftServer(): Promise<void> {
    const cfg = this.buildDraftConfig();
    if (cfg.host.length === 0) {
      promptAction.showToast({ message: '请填写 Host / IP 地址' });
      return;
    }
    if (cfg.username.length === 0) {
      promptAction.showToast({ message: '请填写 SSH 用户名' });
      return;
    }
    const ctx = getContext(this) as common.Context;
    await AgentConfigStore.getInstance().upsertRemoteServer(ctx, cfg, this.editMakeDefault);
    this.refreshFromStore();
    promptAction.showToast({ message: this.isNewServer ? `已添加 ${cfg.name}` : `已保存 ${cfg.name}` });
    this.viewMode = 'list';
  }

  private async toggleServerEnabled(srv: RemoteServerConfig, nextEnabled: boolean): Promise<void> {
    const ctx = getContext(this) as common.Context;
    await AgentConfigStore.getInstance().setServerEnabled(ctx, srv.id, nextEnabled);
    this.refreshFromStore();
  }

  private async makeServerDefault(srv: RemoteServerConfig): Promise<void> {
    const ctx = getContext(this) as common.Context;
    await AgentConfigStore.getInstance().setDefaultServer(ctx, srv.id);
    this.refreshFromStore();
    promptAction.showToast({ message: `已将 "${srv.name}" 设为默认 SSH` });
  }

  private async confirmDeleteServer(srv: RemoteServerConfig): Promise<void> {
    const ctx = getContext(this) as common.Context;
    await AgentConfigStore.getInstance().deleteRemoteServer(ctx, srv.id);
    if (this.lastTestServerId === srv.id) {
      this.lastTestServerId = '';
      this.lastTestMessage = '';
    }
    this.pendingDeleteId = '';
    this.refreshFromStore();
    promptAction.showToast({ message: `已删除 "${srv.name}"` });
  }

  private async testExistingServer(srv: RemoteServerConfig): Promise<void> {
    if (this.testingServerId.length > 0) {
      return;
    }
    this.testingServerId = srv.id;
    this.lastTestServerId = srv.id;
    this.lastTestOk = false;
    this.lastTestMessage = '正在连接...';
    try {
      const res = await RemoteBashTool.testConnection(srv);
      if (res.ok) {
        const line = (res.output ?? '').trim().split('\n')[0] || '连接成功';
        this.lastTestOk = true;
        this.lastTestMessage = `连接成功: ${line}`;
      } else {
        this.lastTestOk = false;
        this.lastTestMessage = `连接失败: ${res.error || 'Exit ' + res.exitCode}`;
      }
    } catch (err) {
      this.lastTestOk = false;
      this.lastTestMessage = `连接异常: ${err}`;
    } finally {
      this.testingServerId = '';
    }
  }

  private getServerItemKey(srv: RemoteServerConfig): string {
    const isDef = srv.id === this.defaultServerId ? '1' : '0';
    const isDel = srv.id === this.pendingDeleteId ? '1' : '0';
    const isTst = srv.id === this.testingServerId ? '1' : '0';
    const testMsg = srv.id === this.lastTestServerId ? `${this.lastTestOk ? '1' : '0'}:${this.lastTestMessage}` : '';
    return `${srv.id}|${srv.name}|${srv.description}|${srv.enabled ? '1' : '0'}|${srv.host}:${srv.port}|${srv.username}|${isDef}|${isDel}|${isTst}|${testMsg}`;
  }

  @Builder
  ServerCard(srv: RemoteServerConfig) {
    Column({ space: 10 }) {
      // Top row: server name + badges + enable toggle
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(srv.name)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(srv.enabled ? $r('sys.color.font_primary') : $r('sys.color.font_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '62%' })

            if (srv.id === this.defaultServerId) {
              Text('默认')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.icon_emphasize'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor('rgba(10, 89, 247, 0.12)')
            }

            if (!srv.enabled) {
              Text('已停用')
                .fontSize(11)
                .fontColor($r('sys.color.font_tertiary'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('sys.color.comp_background_tertiary'))
            }
          }
          .alignItems(VerticalAlign.Center)

          Text(`${srv.username}@${srv.host}:${srv.port} · ${this.getAuthBadgeLabel(srv)}`)
            .fontSize(13)
            .fontColor($r('sys.color.font_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (srv.description.length > 0) {
            Text(srv.description)
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onClick(() => {
          this.openEditForm(srv);
        })

        Toggle({ type: ToggleType.Switch, isOn: srv.enabled })
          .selectedColor($r('sys.color.icon_emphasize'))
          .onChange((isOn: boolean) => {
            if (isOn !== srv.enabled) {
              this.toggleServerEnabled(srv, isOn);
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // Inline test status for this server
      if (this.lastTestServerId === srv.id && this.lastTestMessage.length > 0) {
        Text(this.lastTestMessage)
          .fontSize(12)
          .fontColor(this.lastTestOk ? '#166534' : '#b91c1c')
          .width('100%')
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(10)
          .backgroundColor(this.lastTestOk ? '#f0fdf4' : '#fef2f2')
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Divider()
        .color($r('sys.color.comp_divider'))
        .strokeWidth(0.5)

      // Action row or inline delete confirmation
      if (this.pendingDeleteId === srv.id) {
        Row({ space: 8 }) {
          Text(`确认删除 "${srv.name}"？`)
            .fontSize(13)
            .fontColor('#b91c1c')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Button('取消')
            .height(30)
            .fontSize(12)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .fontColor($r('sys.color.font_primary'))
            .borderRadius(10)
            .onClick(() => {
              this.pendingDeleteId = '';
            })

          Button('确认删除')
            .height(30)
            .fontSize(12)
            .padding({ left: 12, right: 12 })
            .backgroundColor('#dc2626')
            .fontColor(Color.White)
            .borderRadius(10)
            .onClick(() => {
              this.confirmDeleteServer(srv);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      } else {
        Row({ space: 8 }) {
          Button('编辑')
            .height(30)
            .fontSize(12)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .fontColor($r('sys.color.font_primary'))
            .borderRadius(10)
            .onClick(() => {
              this.openEditForm(srv);
            })

          Button(this.testingServerId === srv.id ? '测试中...' : '测试连接')
            .height(30)
            .fontSize(12)
            .padding({ left: 12, right: 12 })
            .enabled(this.testingServerId.length === 0)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .fontColor($r('sys.color.font_primary'))
            .borderRadius(10)
            .onClick(() => {
              this.testExistingServer(srv);
            })

          if (srv.id !== this.defaultServerId && srv.enabled) {
            Button('设为默认')
              .height(30)
              .fontSize(12)
              .padding({ left: 12, right: 12 })
              .backgroundColor('rgba(10, 89, 247, 0.10)')
              .fontColor($r('sys.color.icon_emphasize'))
              .borderRadius(10)
              .onClick(() => {
                this.makeServerDefault(srv);
              })
          }

          Blank()

          Button('删除')
            .height(30)
            .fontSize(12)
            .padding({ left: 12, right: 12 })
            .backgroundColor('rgba(220, 38, 38, 0.08)')
            .fontColor('#dc2626')
            .borderRadius(10)
            .onClick(() => {
              this.pendingDeleteId = srv.id;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('sys.color.comp_background_list_card'))
    .borderRadius(20)
    .border({
      width: srv.id === this.defaultServerId && srv.enabled ? 1 : 0,
      color: srv.id === this.defaultServerId && srv.enabled ? 'rgba(10, 89, 247, 0.35)' : Color.Transparent
    })
  }

  @Builder
  ListBody() {
    List({ space: 12 }) {
      // Overview & Quick Action Card
      ListItem() {
        Column({ space: 12 }) {
          Column({ space: 4 }) {
            Text(this.servers.length > 0
              ? `已配置 ${this.servers.length} 台服务器 · ${this.getEnabledCount()} 台已启用`
              : '支持多台 SSH 主机并行连接')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))

            Text('AI 可通过 remote_bash(action="list") 查询可用主机，并通过 server 参数指定任意一台或多台主机并行执行命令。')
              .fontSize(12)
              .fontColor($r('sys.color.font_secondary'))
              .lineHeight(18)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')

          Row({ space: 10 }) {
            Button({ type: ButtonType.Normal, stateEffect: true }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.plus'))
                  .fontSize(15)
                  .fontColor([$r('sys.color.font_on_primary')])
                Text('添加 SSH 服务器')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('sys.color.font_on_primary'))
              }
              .alignItems(VerticalAlign.Center)
            }
            .layoutWeight(1)
            .height(42)
            .backgroundColor($r('sys.color.icon_emphasize'))
            .borderRadius(12)
            .onClick(() => {
              this.openAddForm(false);
            })

            if (!this.hasHiShPreset()) {
              Button('添加 HiSH')
                .height(42)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .padding({ left: 16, right: 16 })
                .backgroundColor('#f0fdf4')
                .fontColor('#166534')
                .border({ width: 1, color: '#bbf7d0' })
                .borderRadius(12)
                .onClick(() => {
                  this.openAddForm(true);
                })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)
      }

      if (this.servers.length === 0) {
        ListItem() {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.doc_plaintext'))
              .fontSize(32)
              .fontColor([$r('sys.color.icon_tertiary')])

            Text('尚未配置 SSH 服务器')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))

            Text('点击上方按钮添加本机 HiSH (127.0.0.1:2222) 或多台远程 Linux / macOS 开发机。')
              .fontSize(13)
              .fontColor($r('sys.color.font_secondary'))
              .lineHeight(19)
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 36, bottom: 36 })
          .backgroundColor($r('sys.color.comp_background_list_card'))
          .borderRadius(20)
          .alignItems(HorizontalAlign.Center)
        }
      } else {
        ListItem() {
          Text('已配置服务器')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_secondary'))
            .padding({ left: 12, top: 2 })
        }

        ForEach(this.servers, (srv: RemoteServerConfig) => {
          ListItem() {
            this.ServerCard(srv)
          }
        }, (srv: RemoteServerConfig) => this.getServerItemKey(srv))
      }
    }
    .layoutWeight(1)
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 28 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  EditBody() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.isNewServer) {
          Button('一键预填 HiSH 本地 Linux (127.0.0.1:2222)')
            .width('100%')
            .height(42)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .backgroundColor('#f0fdf4')
            .fontColor('#166534')
            .border({ width: 1, color: '#bbf7d0' })
            .borderRadius(14)
            .onClick(() => {
              this.editName = 'HiSH 本地 Linux';
              this.editDescription = '本机 HiSH Linux 环境';
              this.editHost = '127.0.0.1';
              this.editPort = '2222';
              this.editUser = 'root';
              this.editWorkDir = '/root';
              if (!this.editPassword) {
                this.editPassword = 'swai123';
              }
              this.formTestResult = '';
            })
        }

        // Card 1: Basic identity & status
        Column({ space: 12 }) {
          Row({ space: 12 }) {
            Row({ space: 8 }) {
              Text('启用此服务器')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
              Toggle({ type: ToggleType.Switch, isOn: this.editEnabled })
                .selectedColor($r('sys.color.icon_emphasize'))
                .onChange((isOn: boolean) => {
                  this.editEnabled = isOn;
                })
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)

            Row({ space: 8 }) {
              Text('设为默认')
                .fontSize(14)
                .fontColor($r('sys.color.font_primary'))
              Toggle({ type: ToggleType.Switch, isOn: this.editMakeDefault })
                .selectedColor($r('sys.color.icon_emphasize'))
                .onChange((isOn: boolean) => {
                  this.editMakeDefault = isOn;
                })
            }
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')

          Divider()
            .color($r('sys.color.comp_divider'))
            .strokeWidth(0.5)

          TextInput({ text: this.editName, placeholder: '名称 / 别名 (如 GPU-L20、HiSH，供 AI 识别)' })
            .fontSize(14)
            .width('100%')
            .onChange((v: string) => { this.editName = v; })

          TextInput({ text: this.editDescription, placeholder: '用途说明 (可选，如 训练机 / 部署服务器)' })
            .fontSize(14)
            .width('100%')
            .onChange((v: string) => { this.editDescription = v; })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        // Card 2: Connection & Credentials
        Column({ space: 10 }) {
          Text('连接配置')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_secondary'))
            .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.editHost, placeholder: 'Host / IP (如 192.168.1.10)' })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string) => { this.editHost = v; })
            TextInput({ text: this.editPort, placeholder: '22' })
              .type(InputType.Number)
              .fontSize(14)
              .width(88)
              .onChange((v: string) => { this.editPort = v; })
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.editUser, placeholder: '用户名 (如 root)' })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string) => { this.editUser = v; })
            TextInput({ text: this.editWorkDir, placeholder: '默认目录 (如 /root)' })
              .fontSize(14)
              .layoutWeight(1)
              .onChange((v: string) => { this.editWorkDir = v; })
          }
          .width('100%')

          TextInput({ text: this.editPassword, placeholder: 'SSH 密码 (与下方 PEM 私钥至少填一项)' })
            .type(InputType.Password)
            .fontSize(14)
            .width('100%')
            .onChange((v: string) => { this.editPassword = v; })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        // Card 3: Advanced Auth (PEM Private Key & Host Fingerprint)
        Column({ space: 10 }) {
          Row() {
            Text(this.showAdvancedAuth ? '收起私钥与主机指纹' : 'PEM 私钥与主机指纹 (可选)')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(16)
              .fontColor([$r('sys.color.icon_tertiary')])
              .rotate({ angle: this.showAdvancedAuth ? 90 : 0 })
          }
          .width('100%')
          .padding({ top: 2, bottom: 2 })
          .onClick(() => {
            this.showAdvancedAuth = !this.showAdvancedAuth;
          })

          if (this.showAdvancedAuth) {
            TextArea({
              text: this.editPrivateKeyPem,
              placeholder: 'RSA PEM 私钥 (-----BEGIN ... PRIVATE KEY-----)'
            })
              .fontSize(12)
              .width('100%')
              .height(120)
              .onChange((v: string) => { this.editPrivateKeyPem = v; })

            TextInput({
              text: this.editFingerprint,
              placeholder: '预期主机指纹 SHA256:... (留空不固定)'
            })
              .fontSize(13)
              .width('100%')
              .onChange((v: string) => { this.editFingerprint = v; })
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(20)

        if (this.formTestResult.length > 0) {
          Text(this.formTestResult)
            .fontSize(13)
            .fontColor(this.formTestOk ? '#166534' : '#b91c1c')
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor(this.formTestOk ? '#f0fdf4' : '#fef2f2')
            .maxLines(4)
        }

        // Action Buttons
        Row({ space: 10 }) {
          Button(this.formTesting ? '正在测试...' : '测试连接')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .enabled(!this.formTesting)
            .backgroundColor($r('sys.color.comp_background_list_card'))
            .fontColor($r('sys.color.font_primary'))
            .borderRadius(14)
            .onClick(() => {
              this.testDraftConnection();
            })

          Button('保存服务器')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .backgroundColor($r('sys.color.icon_emphasize'))
            .fontColor($r('sys.color.font_on_primary'))
            .borderRadius(14)
            .onClick(() => {
              this.saveDraftServer();
            })
        }
        .width('100%')
        .padding({ top: 4 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 32 })
    }
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    if (this.isOpen) {
      Column() {
        // 1. Standard HarmonyOS Full-Screen Top Navigation Bar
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
              this.handleBackPress();
            })

            Blank()

            if (this.viewMode === 'list') {
              Button({ type: ButtonType.Circle, stateEffect: true }) {
                SymbolGlyph($r('sys.symbol.plus'))
                  .fontSize(20)
                  .fontColor([$r('sys.color.icon_primary')])
              }
              .width(38)
              .height(38)
              .backgroundColor(Color.Transparent)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.openAddForm(false);
              })
            } else {
              Blank().width(38)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.viewMode === 'list'
            ? '本地 Linux / SSH'
            : (this.isNewServer ? '新增 SSH 服务器' : '编辑 SSH 服务器'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
        }
        .width('100%')
        .height(48)
        .padding({ left: 10, right: 10 })

        // 2. Full-Screen Content
        if (this.viewMode === 'list') {
          this.ListBody()
        } else {
          this.EditBody()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('sys.color.background_secondary'))
      .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseInOut }))
    }
  }
}
