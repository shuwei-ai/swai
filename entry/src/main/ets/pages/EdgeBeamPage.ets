/*
 * EdgeBeamPage: Fullscreen non-touchable perimeter glow window (`swai_edge_beam`).
 *
 * Inspired by dsh-go EdgeBeam:
 * - Active (running/thinking/tool): flowing cyan -> blue -> indigo -> violet perimeter beam.
 * - Confirm: warm amber breathing perimeter glow.
 * - Paused: thin static low-distraction slate-blue rim.
 * - Done / Error: brief emerald / rose perimeter cue.
 * - Capture hidden: instant opacity(0) so screenshots/OCR remain 100% clean.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import animator, { AnimatorResult } from '@ohos.animator';

@Entry
@Component
struct EdgeBeamPage {
  @StorageProp('aiOverlayActive') @Watch('onStateChanged') overlayActive: boolean = false;
  @StorageProp('aiOverlayStatus') @Watch('onStateChanged') overlayStatus: string = 'idle';
  @StorageProp('aiOverlayCaptureHidden') @Watch('onStateChanged') captureHidden: boolean = false;
  @StorageProp('aiOverlayPaused') @Watch('onStateChanged') overlayPaused: boolean = false;

  private canvasSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private canvasReady: boolean = false;
  private beamAnimator: AnimatorResult | null = null;
  private phase: number = 0;

  aboutToDisappear(): void {
    this.stopAnimator();
  }

  private onStateChanged(): void {
    const shouldAnimate = this.overlayActive && !this.overlayPaused && !this.captureHidden &&
      (this.overlayStatus === 'running' || this.overlayStatus === 'thinking' ||
        this.overlayStatus === 'tool' || this.overlayStatus === 'confirm');
    if (shouldAnimate) {
      this.startAnimator();
    } else {
      this.stopAnimator();
      this.drawFrame();
    }
  }

  private startAnimator(): void {
    if (this.beamAnimator !== null) {
      return;
    }
    try {
      const anim = animator.create({
        duration: 3600,
        easing: 'linear',
        delay: 0,
        fill: 'none',
        direction: 'normal',
        iterations: -1,
        begin: 0,
        end: Math.PI * 2
      });
      anim.onFrame = (val: number) => {
        this.phase = val;
        this.drawFrame();
      };
      this.beamAnimator = anim;
      anim.play();
    } catch (_err) {
      this.drawFrame();
    }
  }

  private stopAnimator(): void {
    if (this.beamAnimator !== null) {
      try {
        this.beamAnimator.cancel();
      } catch (_err) {
        // ignore
      }
      this.beamAnimator = null;
    }
  }

  private traceRoundedRect(w: number, h: number, inset: number, radius: number): void {
    const x = inset;
    const y = inset;
    const rw = Math.max(2, w - inset * 2);
    const rh = Math.max(2, h - inset * 2);
    const r = Math.min(radius, rw / 2, rh / 2);

    this.ctx.beginPath();
    this.ctx.moveTo(x + r, y);
    this.ctx.lineTo(x + rw - r, y);
    this.ctx.arcTo(x + rw, y, x + rw, y + r, r);
    this.ctx.lineTo(x + rw, y + rh - r);
    this.ctx.arcTo(x + rw, y + rh, x + rw - r, y + rh, r);
    this.ctx.lineTo(x + r, y + rh);
    this.ctx.arcTo(x, y + rh, x, y + rh - r, r);
    this.ctx.lineTo(x, y + r);
    this.ctx.arcTo(x, y, x + r, y, r);
    this.ctx.closePath();
  }

  private drawFrame(): void {
    if (!this.canvasReady) {
      return;
    }
    const w = this.ctx.width;
    const h = this.ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    this.ctx.clearRect(0, 0, w, h);

    if (!this.overlayActive || this.captureHidden) {
      return;
    }

    const cornerRadius = 38;

    // Paused: subtle static thin rim (3.5vp), zero distraction
    if (this.overlayPaused || this.overlayStatus === 'paused') {
      this.ctx.save();
      this.traceRoundedRect(w, h, 2, cornerRadius);
      this.ctx.strokeStyle = 'rgba(148, 163, 184, 0.55)';
      this.ctx.lineWidth = 3.5;
      this.ctx.stroke();
      this.ctx.restore();
      return;
    }

    const cx = w / 2;
    const cy = h / 2;
    const dx = Math.cos(this.phase) * w * 0.65;
    const dy = Math.sin(this.phase) * h * 0.65;

    const grad = this.ctx.createLinearGradient(cx - dx, cy - dy, cx + dx, cy + dy);
    if (this.overlayStatus === 'confirm') {
      grad.addColorStop(0.0, 'rgba(245, 158, 11, 0.92)');
      grad.addColorStop(0.5, 'rgba(251, 191, 36, 0.95)');
      grad.addColorStop(1.0, 'rgba(249, 115, 22, 0.92)');
    } else if (this.overlayStatus === 'done') {
      grad.addColorStop(0.0, 'rgba(16, 185, 129, 0.85)');
      grad.addColorStop(0.5, 'rgba(52, 211, 153, 0.92)');
      grad.addColorStop(1.0, 'rgba(6, 182, 212, 0.85)');
    } else if (this.overlayStatus === 'error') {
      grad.addColorStop(0.0, 'rgba(239, 68, 68, 0.85)');
      grad.addColorStop(0.5, 'rgba(244, 63, 94, 0.92)');
      grad.addColorStop(1.0, 'rgba(251, 113, 133, 0.85)');
    } else {
      // Active blue-violet flowing beam
      grad.addColorStop(0.0, 'rgba(56, 189, 248, 0.95)');
      grad.addColorStop(0.32, 'rgba(59, 130, 246, 0.95)');
      grad.addColorStop(0.68, 'rgba(99, 102, 241, 0.95)');
      grad.addColorStop(1.0, 'rgba(168, 85, 247, 0.95)');
    }

    const pulse = 0.88 + 0.12 * Math.sin(this.phase * 2);

    // Layer 1: Soft outer ambient halo
    this.ctx.save();
    this.ctx.globalAlpha = 0.24 * pulse;
    this.traceRoundedRect(w, h, 8, cornerRadius);
    this.ctx.strokeStyle = grad;
    this.ctx.lineWidth = 18;
    this.ctx.stroke();
    this.ctx.restore();

    // Layer 2: Mid luminous aura
    this.ctx.save();
    this.ctx.globalAlpha = 0.45 * pulse;
    this.traceRoundedRect(w, h, 4.5, cornerRadius);
    this.ctx.strokeStyle = grad;
    this.ctx.lineWidth = 9;
    this.ctx.stroke();
    this.ctx.restore();

    // Layer 3: Crisp bright inner edge line
    this.ctx.save();
    this.ctx.globalAlpha = 0.95;
    this.traceRoundedRect(w, h, 1.8, cornerRadius);
    this.ctx.strokeStyle = grad;
    this.ctx.lineWidth = 3.2;
    this.ctx.stroke();
    this.ctx.restore();
  }

  build() {
    Stack() {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .hitTestBehavior(HitTestMode.None)
        .onReady(() => {
          this.canvasReady = true;
          this.onStateChanged();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
    .opacity(this.captureHidden ? 0 : 1)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
  }
}
