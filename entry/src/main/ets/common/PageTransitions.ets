/*
 * PageTransitions: Shared HarmonyOS UX-compliant full-screen page transitions.
 *
 * HarmonyOS UX guidelines (2.1.5.2.2) require full-screen page transitions to last
 * at least 200ms (< 8.5"), 250ms (8.5" - 12"), and 300ms (> 12").
 * Using a 350ms enter / 320ms exit slide + opacity combination satisfies all form
 * factors and avoids frame-diff truncation caused by pure-opacity easing.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import { curves } from '@kit.ArkUI';

export const FULLSCREEN_TRANSITION_ENTER_MS: number = 350;
export const FULLSCREEN_TRANSITION_EXIT_MS: number = 320;

export function buildFullScreenPageTransition(): TransitionEffect {
  return TransitionEffect.asymmetric(
    TransitionEffect.move(TransitionEdge.END)
      .combine(TransitionEffect.OPACITY)
      .animation({
        duration: FULLSCREEN_TRANSITION_ENTER_MS,
        curve: curves.cubicBezierCurve(0.2, 0.0, 0.2, 1.0)
      }),
    TransitionEffect.move(TransitionEdge.END)
      .combine(TransitionEffect.OPACITY)
      .animation({
        duration: FULLSCREEN_TRANSITION_EXIT_MS,
        curve: curves.cubicBezierCurve(0.4, 0.0, 1.0, 1.0)
      })
  );
}
