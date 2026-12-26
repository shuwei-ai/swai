/*
 * AiFloatOverlayManager: Primary dual TYPE_FLOAT overlay controller for cross-app UI automation.
 *
 * Window 1 (`swai_edge_beam`): Fullscreen non-touchable, non-focusable perimeter glow (`EdgeBeamPage`).
 * Window 2 (`swai_float_capsule`): Compact top-centered touchable dark-island capsule (`FloatCapsulePage`).
 *
 * Both windows are prewarmed while Swai is in foreground and hidden until needed, avoiding
 * HarmonyOS background window-creation limits. If `SYSTEM_FLOAT_WINDOW` is unavailable (e.g.,
 * unsigned build without ACL), `prewarm()` returns false and ThinkingCapsuleManager falls back
 * cleanly to PiPWindow + LiveView.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';

const DOMAIN: number = 0x3207;
const TAG: string = 'AiFloatOverlay';

const BEAM_WINDOW_NAME: string = 'swai_edge_beam';
const CAPSULE_WINDOW_NAME: string = 'swai_float_capsule';

const CAPSULE_COLLAPSED_W_VP: number = 304;
const CAPSULE_COLLAPSED_H_VP: number = 56;
const CAPSULE_EXPANDED_W_VP: number = 324;
const CAPSULE_EXPANDED_H_VP: number = 228;
const CAPSULE_TOP_MARGIN_VP: number = 44;
const CAPSULE_EDGE_PAD_VP: number = 10;

export interface FloatOverlayRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface FloatOverlayState {
  active: boolean;
  status: string;
  headline: string;
  subtext: string;
  appLabel: string;
  stepCount: number;
  elapsedSec: number;
  progressPct: number;
  paused: boolean;
  recentSteps: string[];
}

export class AiFloatOverlayManager {
  private static instance: AiFloatOverlayManager = new AiFloatOverlayManager();

  private context: common.UIAbilityContext | null = null;
  private beamWin: window.Window | null = null;
  private capsuleWin: window.Window | null = null;
  private available: boolean = false;
  private visible: boolean = false;
  private expanded: boolean = false;
  private passThrough: boolean = false;
  private captureHidden: boolean = false;
  private prewarmPromise: Promise<boolean> | null = null;
  private lastError: string = '';

  // Display metrics & capsule position (in physical pixels)
  private density: number = 3.0;
  private screenWidthPx: number = 1260;
  private screenHeightPx: number = 2720;
  private capsuleX: number = 0;
  private capsuleY: number = 0;
  private capsuleW: number = 0;
  private capsuleH: number = 0;
  private dragStartX: number = 0;
  private dragStartY: number = 0;

  // Callbacks wired by ThinkingCapsuleManager
  private onStopRequested: (() => void) | null = null;
  private onTogglePauseRequested: (() => void) | null = null;
  private onReturnToAppRequested: (() => void) | null = null;

  static getInstance(): AiFloatOverlayManager {
    return AiFloatOverlayManager.instance;
  }

  private constructor() {
    this.initAppStorageDefaults();
  }

  private initAppStorageDefaults(): void {
    AppStorage.setOrCreate('aiOverlayActive', false);
    AppStorage.setOrCreate('aiOverlayStatus', 'idle');
    AppStorage.setOrCreate('aiOverlayHeadline', '正在执行任务');
    AppStorage.setOrCreate('aiOverlaySubtext', '点按展开 · 可随时暂停或中止');
    AppStorage.setOrCreate('aiOverlayAppLabel', '');
    AppStorage.setOrCreate('aiOverlayStepCount', 0);
    AppStorage.setOrCreate('aiOverlayElapsedSec', 0);
    AppStorage.setOrCreate('aiOverlayProgressPct', 16);
    AppStorage.setOrCreate('aiOverlayExpanded', false);
    AppStorage.setOrCreate('aiOverlayCaptureHidden', false);
    AppStorage.setOrCreate('aiOverlayPaused', false);
    AppStorage.setOrCreate('aiOverlayRecentSteps', [] as string[]);
  }

  setCallbacks(
    onStop: (() => void) | null,
    onTogglePause: (() => void) | null,
    onReturnToApp: (() => void) | null
  ): void {
    this.onStopRequested = onStop;
    this.onTogglePauseRequested = onTogglePause;
    this.onReturnToAppRequested = onReturnToApp;
  }

  isAvailable(): boolean {
    return this.available && this.beamWin !== null && this.capsuleWin !== null;
  }

  isVisible(): boolean {
    return this.isAvailable() && this.visible;
  }

  getLastError(): string {
    return this.lastError;
  }

  private refreshDisplayMetrics(): void {
    try {
      const def = display.getDefaultDisplaySync();
      if (def.width > 0) {
        this.screenWidthPx = def.width;
      }
      if (def.height > 0) {
        this.screenHeightPx = def.height;
      }
      if (def.densityPixels > 0) {
        this.density = def.densityPixels;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getDefaultDisplaySync failed: %{public}s', String(err));
    }
  }

  private vpToPx(vp: number): number {
    return Math.max(1, Math.round(vp * this.density));
  }

  private clampCapsulePosition(x: number, y: number, w: number, h: number): [number, number] {
    const padPx = this.vpToPx(CAPSULE_EDGE_PAD_VP);
    const maxX = Math.max(padPx, this.screenWidthPx - w - padPx);
    const maxY = Math.max(padPx, this.screenHeightPx - h - padPx);
    const clampedX = Math.min(Math.max(padPx, Math.round(x)), maxX);
    const clampedY = Math.min(Math.max(padPx, Math.round(y)), maxY);
    return [clampedX, clampedY];
  }

  async prewarm(context: common.UIAbilityContext): Promise<boolean> {
    this.context = context;
    if (this.isAvailable()) {
      return true;
    }
    if (this.prewarmPromise !== null) {
      return await this.prewarmPromise;
    }
    this.prewarmPromise = this.doPrewarm(context).finally(() => {
      this.prewarmPromise = null;
    });
    return await this.prewarmPromise;
  }

  private async doPrewarm(context: common.UIAbilityContext): Promise<boolean> {
    this.refreshDisplayMetrics();
    this.lastError = '';

    let createdBeam: window.Window | null = null;
    let createdCapsule: window.Window | null = null;

    try {
      // Window 1: Fullscreen non-touchable edge glow (bottom layer)
      createdBeam = await window.createWindow({
        name: BEAM_WINDOW_NAME,
        windowType: window.WindowType.TYPE_FLOAT,
        ctx: context
      });
      await createdBeam.setUIContent('pages/EdgeBeamPage');
      await createdBeam.setWindowLayoutFullScreen(true);
      try {
        await createdBeam.setWindowSystemBarEnable([]);
      } catch (_err) {
        // Optional on some devices/ROMs
      }
      await createdBeam.resize(this.screenWidthPx, this.screenHeightPx);
      await createdBeam.moveWindowTo(0, 0);
      createdBeam.setWindowBackgroundColor('#00000000');
      await createdBeam.setWindowTouchable(false);
      await createdBeam.setWindowFocusable(false);
      await createdBeam.setWindowKeepScreenOn(true);
      try {
        await createdBeam.minimize();
      } catch (_err) {
        // Newly created float windows start hidden until showWindow()
      }

      // Window 2: Compact top-centered floating control capsule (top layer)
      createdCapsule = await window.createWindow({
        name: CAPSULE_WINDOW_NAME,
        windowType: window.WindowType.TYPE_FLOAT,
        ctx: context
      });
      await createdCapsule.setUIContent('pages/FloatCapsulePage');
      this.expanded = false;
      this.capsuleW = this.vpToPx(CAPSULE_COLLAPSED_W_VP);
      this.capsuleH = this.vpToPx(CAPSULE_COLLAPSED_H_VP);
      const initX = Math.round((this.screenWidthPx - this.capsuleW) / 2);
      const initY = this.vpToPx(CAPSULE_TOP_MARGIN_VP);
      const clamped = this.clampCapsulePosition(initX, initY, this.capsuleW, this.capsuleH);
      this.capsuleX = clamped[0];
      this.capsuleY = clamped[1];

      await createdCapsule.resize(this.capsuleW, this.capsuleH);
      await createdCapsule.moveWindowTo(this.capsuleX, this.capsuleY);
      createdCapsule.setWindowBackgroundColor('#00000000');
      await createdCapsule.setWindowTouchable(true);
      await createdCapsule.setWindowFocusable(false);
      await createdCapsule.setWindowKeepScreenOn(true);
      try {
        await createdCapsule.minimize();
      } catch (_err) {
        // Newly created float windows start hidden until showWindow()
      }

      this.beamWin = createdBeam;
      this.capsuleWin = createdCapsule;
      this.available = true;
      this.visible = false;
      this.passThrough = false;
      this.captureHidden = false;
      AppStorage.setOrCreate('aiOverlayExpanded', false);
      AppStorage.setOrCreate('aiOverlayCaptureHidden', false);

      hilog.info(DOMAIN, TAG, 'Dual TYPE_FLOAT overlay prewarmed (screen=%{public}dx%{public}d capsule=%{public}dx%{public}d)',
        this.screenWidthPx, this.screenHeightPx, this.capsuleW, this.capsuleH);
      return true;
    } catch (err) {
      const bErr = err as BusinessError;
      this.lastError = `code=${bErr?.code ?? -1} msg=${bErr?.message ?? String(err)}`;
      hilog.warn(DOMAIN, TAG, 'Dual TYPE_FLOAT prewarm unavailable, will fallback to PiP: %{public}s', this.lastError);
      if (createdCapsule !== null) {
        try { await createdCapsule.destroyWindow(); } catch (_e) {}
      }
      if (createdBeam !== null) {
        try { await createdBeam.destroyWindow(); } catch (_e) {}
      }
      this.beamWin = null;
      this.capsuleWin = null;
      this.available = false;
      this.visible = false;
      return false;
    }
  }

  syncState(state: FloatOverlayState): void {
    AppStorage.setOrCreate('aiOverlayActive', state.active);
    AppStorage.setOrCreate('aiOverlayStatus', state.status);
    AppStorage.setOrCreate('aiOverlayHeadline', state.headline);
    AppStorage.setOrCreate('aiOverlaySubtext', state.subtext);
    AppStorage.setOrCreate('aiOverlayAppLabel', state.appLabel);
    AppStorage.setOrCreate('aiOverlayStepCount', state.stepCount);
    AppStorage.setOrCreate('aiOverlayElapsedSec', state.elapsedSec);
    AppStorage.setOrCreate('aiOverlayProgressPct', state.progressPct);
    AppStorage.setOrCreate('aiOverlayPaused', state.paused);
    AppStorage.setOrCreate('aiOverlayRecentSteps', state.recentSteps.slice(0, 4));
  }

  async show(): Promise<void> {
    if (!this.isAvailable()) {
      return;
    }
    if (this.visible) {
      return;
    }
    try {
      // Show bottom beam first, then top interactive capsule so z-order stays deterministic
      if (this.beamWin) {
        await this.beamWin.setWindowTouchable(false);
        await this.beamWin.showWindow();
      }
      if (this.capsuleWin) {
        await this.capsuleWin.setWindowTouchable(!this.passThrough);
        await this.capsuleWin.showWindow();
      }
      this.visible = true;
      hilog.info(DOMAIN, TAG, 'Dual TYPE_FLOAT overlay shown');
    } catch (err) {
      const bErr = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'show() failed: code=%{public}d msg=%{public}s',
        bErr?.code ?? -1, bErr?.message ?? String(err));
    }
  }

  async hide(): Promise<void> {
    if (!this.isAvailable()) {
      this.visible = false;
      return;
    }
    if (!this.visible) {
      return;
    }
    this.visible = false;
    this.passThrough = false;
    this.captureHidden = false;
    AppStorage.setOrCreate('aiOverlayCaptureHidden', false);
    if (this.expanded) {
      await this.setExpanded(false);
    }
    try {
      if (this.capsuleWin) {
        await this.capsuleWin.minimize();
      }
      if (this.beamWin) {
        await this.beamWin.minimize();
      }
      hilog.info(DOMAIN, TAG, 'Dual TYPE_FLOAT overlay hidden');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'hide() failed: %{public}s', String(err));
    }
  }

  /**
   * Toggle touch pass-through on the capsule window during injected clicks/swipes.
   * Keeps the capsule visually visible (no flicker) while letting events land underneath.
   */
  async setPassThrough(passThrough: boolean): Promise<void> {
    if (!this.isAvailable() || !this.visible) {
      this.passThrough = false;
      return;
    }
    if (this.passThrough === passThrough) {
      return;
    }
    this.passThrough = passThrough;
    try {
      if (this.capsuleWin) {
        await this.capsuleWin.setWindowTouchable(!passThrough);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setPassThrough(%{public}s) failed: %{public}s', String(passThrough), String(err));
    }
  }

  /**
   * Temporarily hide both overlay layers via opacity(0) before screen capture / OCR,
   * so screenshots and vision models never see the glow or floating capsule.
   */
  async setCaptureHidden(hidden: boolean): Promise<void> {
    if (!this.isAvailable() || !this.visible) {
      this.captureHidden = false;
      AppStorage.setOrCreate('aiOverlayCaptureHidden', false);
      return;
    }
    if (this.captureHidden === hidden) {
      return;
    }
    this.captureHidden = hidden;
    AppStorage.setOrCreate('aiOverlayCaptureHidden', hidden);
    if (hidden) {
      // Wait ~2 frames (40ms) for ArkUI to flush opacity(0) before snapshot_display / screenCap
      await new Promise<void>((resolve) => setTimeout(resolve, 40));
    }
  }

  async toggleExpanded(): Promise<void> {
    await this.setExpanded(!this.expanded);
  }

  async setExpanded(nextExpanded: boolean): Promise<void> {
    if (!this.isAvailable() || !this.capsuleWin) {
      this.expanded = false;
      AppStorage.setOrCreate('aiOverlayExpanded', false);
      return;
    }
    if (this.expanded === nextExpanded) {
      return;
    }
    this.refreshDisplayMetrics();
    this.expanded = nextExpanded;
    AppStorage.setOrCreate('aiOverlayExpanded', nextExpanded);

    const targetW = this.vpToPx(nextExpanded ? CAPSULE_EXPANDED_W_VP : CAPSULE_COLLAPSED_W_VP);
    const targetH = this.vpToPx(nextExpanded ? CAPSULE_EXPANDED_H_VP : CAPSULE_COLLAPSED_H_VP);
    // Keep horizontal center anchored when expanding/collapsing
    const centerX = this.capsuleX + Math.round(this.capsuleW / 2);
    const nextX = centerX - Math.round(targetW / 2);
    const clamped = this.clampCapsulePosition(nextX, this.capsuleY, targetW, targetH);

    this.capsuleW = targetW;
    this.capsuleH = targetH;
    this.capsuleX = clamped[0];
    this.capsuleY = clamped[1];

    try {
      await this.capsuleWin.resize(this.capsuleW, this.capsuleH);
      await this.capsuleWin.moveWindowTo(this.capsuleX, this.capsuleY);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setExpanded(%{public}s) resize failed: %{public}s', String(nextExpanded), String(err));
    }
  }

  beginDrag(): void {
    this.dragStartX = this.capsuleX;
    this.dragStartY = this.capsuleY;
  }

  updateDrag(offsetXvp: number, offsetYvp: number): void {
    if (!this.isAvailable() || !this.capsuleWin) {
      return;
    }
    const targetX = this.dragStartX + Math.round(offsetXvp * this.density);
    const targetY = this.dragStartY + Math.round(offsetYvp * this.density);
    const clamped = this.clampCapsulePosition(targetX, targetY, this.capsuleW, this.capsuleH);
    if (clamped[0] === this.capsuleX && clamped[1] === this.capsuleY) {
      return;
    }
    this.capsuleX = clamped[0];
    this.capsuleY = clamped[1];
    this.capsuleWin.moveWindowTo(this.capsuleX, this.capsuleY).catch((_err: BusinessError) => {
      // Ignore transient move errors during high-frequency drag
    });
  }

  endDrag(): void {
    this.dragStartX = this.capsuleX;
    this.dragStartY = this.capsuleY;
  }

  getCapsuleRectPx(): FloatOverlayRect | null {
    if (!this.isVisible() || this.capsuleW <= 0 || this.capsuleH <= 0) {
      return null;
    }
    return {
      left: this.capsuleX,
      top: this.capsuleY,
      right: this.capsuleX + this.capsuleW,
      bottom: this.capsuleY + this.capsuleH
    };
  }

  triggerStop(): void {
    if (this.onStopRequested) {
      try {
        this.onStopRequested();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'onStopRequested threw: %{public}s', String(err));
      }
    }
  }

  triggerTogglePause(): void {
    if (this.onTogglePauseRequested) {
      try {
        this.onTogglePauseRequested();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'onTogglePauseRequested threw: %{public}s', String(err));
      }
    }
  }

  triggerReturnToApp(): void {
    if (this.onReturnToAppRequested) {
      try {
        this.onReturnToAppRequested();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'onReturnToAppRequested threw: %{public}s', String(err));
      }
    }
  }

  async destroy(): Promise<void> {
    this.visible = false;
    this.available = false;
    this.expanded = false;
    this.passThrough = false;
    this.captureHidden = false;
    AppStorage.setOrCreate('aiOverlayActive', false);
    AppStorage.setOrCreate('aiOverlayCaptureHidden', false);
    AppStorage.setOrCreate('aiOverlayExpanded', false);

    const cap = this.capsuleWin;
    const beam = this.beamWin;
    this.capsuleWin = null;
    this.beamWin = null;

    if (cap !== null) {
      try { await cap.destroyWindow(); } catch (_err) {}
    }
    if (beam !== null) {
      try { await beam.destroyWindow(); } catch (_err) {}
    }
  }
}
