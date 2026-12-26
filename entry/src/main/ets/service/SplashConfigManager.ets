/*
 * SplashConfigManager: Synchronous-init persistent configuration for Swai startup video.
 *
 * Stores config in `${filesDir}/splash/config.json` so EntryAbility.onCreate() can read it
 * synchronously (<1ms) into AppStorage before Index.ets renders its very first frame.
 * Custom videos chosen via PhotoViewPicker / DocumentViewPicker are copied into the app
 * sandbox (`${filesDir}/splash/custom_splash.mp4`) so playback never breaks after restart.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';

const TAG: string = 'SplashConfig';
const DOMAIN: number = 0x3201;

export type SplashVideoPreset = 'ink_whale' | 'blue_whale' | 'custom' | 'off';

export const APP_STORAGE_SPLASH_PRESET: string = 'splashPreset';
export const APP_STORAGE_SPLASH_CUSTOM_PATH: string = 'splashCustomPath';
export const APP_STORAGE_SPLASH_CUSTOM_NAME: string = 'splashCustomName';
export const APP_STORAGE_SPLASH_MUTED: string = 'splashMuted';

const MAX_CUSTOM_VIDEO_BYTES: number = 80 * 1024 * 1024; // 80 MiB cap

export interface SplashConfig {
  preset: SplashVideoPreset;
  customVideoPath: string;
  customVideoName: string;
  muted: boolean;
}

interface PersistedSplashPayload {
  preset?: string;
  customVideoName?: string;
  muted?: boolean;
}

export interface CustomVideoImportResult {
  ok: boolean;
  error?: string;
  displayName?: string;
  sizeBytes?: number;
}

export class SplashConfigManager {
  private static instance: SplashConfigManager | null = null;
  private initialized: boolean = false;
  private splashDir: string = '';
  private configFilePath: string = '';
  private customVideoFilePath: string = '';

  private config: SplashConfig = {
    preset: 'ink_whale',
    customVideoPath: '',
    customVideoName: '',
    muted: true
  };

  static getInstance(): SplashConfigManager {
    if (SplashConfigManager.instance === null) {
      SplashConfigManager.instance = new SplashConfigManager();
    }
    return SplashConfigManager.instance;
  }

  init(context: common.Context): void {
    if (this.initialized) {
      this.syncAppStorage();
      return;
    }
    try {
      const filesDir = context.filesDir;
      this.splashDir = `${filesDir}/splash`;
      this.configFilePath = `${this.splashDir}/config.json`;
      this.customVideoFilePath = `${this.splashDir}/custom_splash.mp4`;
      this.ensureSplashDir();
      this.loadFromDiskSync();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'init failed, using defaults: %{public}s', `${err}`);
    }
    this.initialized = true;
    this.syncAppStorage();
  }

  getConfig(): SplashConfig {
    return {
      preset: this.config.preset,
      customVideoPath: this.config.customVideoPath,
      customVideoName: this.config.customVideoName,
      muted: this.config.muted
    };
  }

  getPresetDisplayName(preset?: SplashVideoPreset, customName?: string): string {
    const target = preset ?? this.config.preset;
    switch (target) {
      case 'ink_whale':
        return '水墨鲸尾（默认）';
      case 'blue_whale':
        return '深海蓝鲸（经典）';
      case 'custom': {
        const name = (customName ?? this.config.customVideoName).trim();
        return name.length > 0 ? `自定义 · ${name}` : '自定义本地视频';
      }
      case 'off':
        return '已关闭';
      default:
        return '水墨鲸尾（默认）';
    }
  }

  hasCustomVideo(): boolean {
    if (!this.customVideoFilePath) {
      return false;
    }
    try {
      return fs.accessSync(this.customVideoFilePath);
    } catch (_err) {
      return false;
    }
  }

  setPreset(preset: SplashVideoPreset): void {
    if (preset === 'custom' && !this.hasCustomVideo()) {
      hilog.warn(DOMAIN, TAG, 'custom video missing on disk, falling back to ink_whale');
      this.config.preset = 'ink_whale';
    } else {
      this.config.preset = preset;
    }
    this.persistSync();
    this.syncAppStorage();
  }

  setMuted(muted: boolean): void {
    this.config.muted = muted;
    this.persistSync();
    this.syncAppStorage();
  }

  async importCustomVideoFromUri(
    context: common.Context,
    uri: string,
    preferredName?: string
  ): Promise<CustomVideoImportResult> {
    if (!this.initialized) {
      this.init(context);
    }
    const cleanUri = (uri ?? '').trim();
    if (cleanUri.length === 0) {
      return { ok: false, error: '未选择视频文件' };
    }

    this.ensureSplashDir();
    const tmpPath = `${this.splashDir}/custom_splash.tmp`;
    let srcFile: fs.File | null = null;
    let dstFile: fs.File | null = null;

    try {
      srcFile = fs.openSync(cleanUri, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(srcFile.fd);
      if (stat.size <= 0) {
        return { ok: false, error: '所选视频文件为空' };
      }
      if (stat.size > MAX_CUSTOM_VIDEO_BYTES) {
        const sizeMb = (stat.size / (1024 * 1024)).toFixed(1);
        return { ok: false, error: `视频过大（${sizeMb} MB），请选择 80 MB 以内的视频` };
      }

      try {
        if (fs.accessSync(tmpPath)) {
          fs.unlinkSync(tmpPath);
        }
      } catch (_unlinkErr) {}

      dstFile = fs.openSync(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const chunkSize = 256 * 1024;
      const buf = new ArrayBuffer(chunkSize);
      let totalCopied = 0;

      while (true) {
        const bytesRead = fs.readSync(srcFile.fd, buf);
        if (bytesRead <= 0) {
          break;
        }
        const writeLen = fs.writeSync(dstFile.fd, buf, { length: bytesRead });
        totalCopied += writeLen;
      }

      fs.closeSync(dstFile);
      dstFile = null;
      fs.closeSync(srcFile);
      srcFile = null;

      if (totalCopied <= 0) {
        try {
          fs.unlinkSync(tmpPath);
        } catch (_e) {}
        return { ok: false, error: '视频读取失败，请重新选择' };
      }

      try {
        if (fs.accessSync(this.customVideoFilePath)) {
          fs.unlinkSync(this.customVideoFilePath);
        }
      } catch (_e) {}
      fs.renameSync(tmpPath, this.customVideoFilePath);

      const displayName = this.extractDisplayName(cleanUri, preferredName);
      this.config.customVideoPath = this.customVideoFilePath;
      this.config.customVideoName = displayName;
      this.config.preset = 'custom';
      this.persistSync();
      this.syncAppStorage();

      hilog.info(DOMAIN, TAG, 'imported custom splash video: %{public}s (%{public}d bytes)', displayName, totalCopied);
      return { ok: true, displayName, sizeBytes: totalCopied };
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'importCustomVideoFromUri failed: %{public}s', `${err}`);
      try {
        if (fs.accessSync(tmpPath)) {
          fs.unlinkSync(tmpPath);
        }
      } catch (_e) {}
      return { ok: false, error: `导入失败: ${err}` };
    } finally {
      if (dstFile !== null) {
        try {
          fs.closeSync(dstFile);
        } catch (_e) {}
      }
      if (srcFile !== null) {
        try {
          fs.closeSync(srcFile);
        } catch (_e) {}
      }
    }
  }

  clearCustomVideo(): void {
    try {
      if (this.customVideoFilePath && fs.accessSync(this.customVideoFilePath)) {
        fs.unlinkSync(this.customVideoFilePath);
      }
    } catch (_err) {}
    this.config.customVideoPath = '';
    this.config.customVideoName = '';
    if (this.config.preset === 'custom') {
      this.config.preset = 'ink_whale';
    }
    this.persistSync();
    this.syncAppStorage();
  }

  private ensureSplashDir(): void {
    if (!this.splashDir) {
      return;
    }
    try {
      if (!fs.accessSync(this.splashDir)) {
        fs.mkdirSync(this.splashDir);
      }
    } catch (_err) {
      try {
        fs.mkdirSync(this.splashDir);
      } catch (_mkdirErr) {}
    }
  }

  private loadFromDiskSync(): void {
    const customExists = this.hasCustomVideo();
    this.config.customVideoPath = customExists ? this.customVideoFilePath : '';

    if (!this.configFilePath || !fs.accessSync(this.configFilePath)) {
      return;
    }
    const raw = fs.readTextSync(this.configFilePath);
    if (!raw || raw.trim().length === 0) {
      return;
    }
    const parsed = JSON.parse(raw) as PersistedSplashPayload;
    const rawPreset = parsed.preset;
    if (rawPreset === 'ink_whale' || rawPreset === 'blue_whale' || rawPreset === 'off') {
      this.config.preset = rawPreset;
    } else if (rawPreset === 'custom') {
      this.config.preset = customExists ? 'custom' : 'ink_whale';
    }
    if (typeof parsed.customVideoName === 'string') {
      this.config.customVideoName = parsed.customVideoName;
    }
    if (typeof parsed.muted === 'boolean') {
      this.config.muted = parsed.muted;
    }
  }

  private persistSync(): void {
    if (!this.configFilePath) {
      return;
    }
    try {
      this.ensureSplashDir();
      const payload: PersistedSplashPayload = {
        preset: this.config.preset,
        customVideoName: this.config.customVideoName,
        muted: this.config.muted
      };
      const file = fs.openSync(
        this.configFilePath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC
      );
      try {
        fs.writeSync(file.fd, JSON.stringify(payload));
      } finally {
        fs.closeSync(file);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'persistSync failed: %{public}s', `${err}`);
    }
  }

  private syncAppStorage(): void {
    AppStorage.setOrCreate(APP_STORAGE_SPLASH_PRESET, this.config.preset);
    AppStorage.setOrCreate(APP_STORAGE_SPLASH_CUSTOM_PATH, this.config.customVideoPath);
    AppStorage.setOrCreate(APP_STORAGE_SPLASH_CUSTOM_NAME, this.config.customVideoName);
    AppStorage.setOrCreate(APP_STORAGE_SPLASH_MUTED, this.config.muted);
  }

  private extractDisplayName(uri: string, preferredName?: string): string {
    if (preferredName && preferredName.trim().length > 0) {
      return preferredName.trim();
    }
    try {
      const decoded = decodeURIComponent(uri);
      const parts = decoded.split('/');
      const last = parts.length > 0 ? parts[parts.length - 1] : '';
      if (last && last.length > 0) {
        return last;
      }
    } catch (_err) {}
    return 'custom_splash.mp4';
  }
}
