"""Pluggable semantic locator pipeline with strict ambiguity guard (App-agnostic)."""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Any, Callable, Dict, List, Optional, Tuple, Union

from .config import get_config
from .core import AmbiguousMatchError, OcrLine, ScreenState, UiNode

INPUT_TYPES = {"TextInput", "TextArea", "SearchField", "RichEditor"}

NAMED_REGIONS: Dict[str, Tuple[float, float, float, float]] = {
    "top": (0.0, 0.0, 1.0, 0.25),
    "bottom": (0.0, 0.72, 1.0, 1.0),
    "left": (0.0, 0.0, 0.45, 1.0),
    "right": (0.55, 0.0, 1.0, 1.0),
    "top_right": (0.55, 0.0, 1.0, 0.22),
    "top_left": (0.0, 0.0, 0.45, 0.22),
    "center": (0.15, 0.25, 0.85, 0.75),
}

RegionSpec = Union[str, Tuple[float, float, float, float], None]


@dataclass
class Match:
    x: int
    y: int
    label: str
    source: str  # "tree_id" | "tree_text" | "tree_contains" | "tree_type" | "ocr" | "jev_disambiguate" | "jev_semantic" | "jev_box" | "rel_pos"
    node: Optional[UiNode] = None
    ocr_line: Optional[OcrLine] = None
    confidence: float = 1.0


def describe_region(rel_x: float, rel_y: float) -> str:
    v = "top" if rel_y < 0.25 else ("bottom" if rel_y > 0.72 else "mid")
    h = "left" if rel_x < 0.35 else ("right" if rel_x > 0.65 else "center")
    return f"{v}-{h}"


def prune_interactive_nodes(
    state: ScreenState,
    *,
    max_candidates: Optional[int] = None,
    region: RegionSpec = None,
    skip_inputs: bool = False,
) -> List[UiNode]:
    """Prunes visible, enabled, deduplicated interactive nodes within System One choice budget."""
    cfg_limit = int(get_config().get("guard", {}).get("jev_max_candidates", 40))
    limit = max(1, min(250, int(max_candidates if max_candidates is not None else cfg_limit)))

    scored: List[Tuple[int, UiNode]] = []
    for n in state.nodes:
        if not n.enabled:
            continue
        if n.right <= n.left or n.bottom <= n.top:
            continue
        if n.cx < 0 or n.cx > state.screen_w or n.cy < 0 or n.cy > state.screen_h:
            continue
        if not _in_region(n.rel_x, n.rel_y, region):
            continue
        if skip_inputs and n.node_type in INPUT_TYPES:
            continue
        has_semantic = bool(n.text or n.desc or n.hint or n.node_id)
        if not (n.clickable or n.scrollable or n.node_type in INPUT_TYPES or has_semantic):
            continue
        # Higher priority (lower rank): clickable with semantic label > editable > clickable unlabeled > semantic text
        if n.clickable and has_semantic:
            rank = 0
        elif n.node_type in INPUT_TYPES:
            rank = 1
        elif n.clickable:
            rank = 2
        elif n.scrollable:
            rank = 3
        else:
            rank = 4
        scored.append((rank, n))

    scored.sort(key=lambda item: (item[0], item[1].index))
    as_matches = [Match(n.cx, n.cy, n.label, "tree_candidate", node=n) for _, n in scored]
    deduped = _dedupe_matches(as_matches)
    return [m.node for m in deduped[:limit] if m.node is not None]


def _in_region(rel_x: float, rel_y: float, region: RegionSpec) -> bool:
    if region is None:
        return True
    box = NAMED_REGIONS.get(region.lower()) if isinstance(region, str) else region
    if not box or len(box) != 4:
        return True
    x0, y0, x1, y1 = box
    return x0 <= rel_x <= x1 and y0 <= rel_y <= y1


def _box_contains_point(node: Optional[UiNode], x: int, y: int) -> bool:
    if node is None:
        return False
    return node.left <= x <= node.right and node.top <= y <= node.bottom


def _dedupe_matches(matches: List[Match], min_dist: int = 28) -> List[Match]:
    """Deduplicates near-identical centers AND parent-child containment (e.g. clickable Row + inner Text)."""
    out: List[Match] = []
    sq = min_dist * min_dist
    for m in matches:
        is_dup = False
        for e in out:
            if (m.x - e.x) ** 2 + (m.y - e.y) ** 2 <= sq:
                is_dup = True
                break
            if _box_contains_point(e.node, m.x, m.y) or _box_contains_point(m.node, e.x, e.y):
                is_dup = True
                break
        if not is_dup:
            out.append(m)
    return out


def _pick_or_fail(
    matches: List[Match],
    index: Optional[int],
    strict: bool,
    desc: str,
    intent: Optional[str] = None,
    disambiguator: Optional[Callable[[List[Match], str], Optional[Match]]] = None,
) -> Optional[Match]:
    if not matches:
        return None
    unique = _dedupe_matches(matches)
    if index is not None:
        return unique[index] if 0 <= index < len(unique) else None
    if strict and len(unique) > 1:
        if intent and disambiguator is not None:
            resolved = disambiguator(unique, intent)
            if resolved is not None:
                return resolved
        summary = "; ".join(f"[{i}] {m.label}@({m.x},{m.y})" for i, m in enumerate(unique[:5]))
        raise AmbiguousMatchError(f"Ambiguous locator ({desc}) matched {len(unique)} distinct targets: {summary}")
    return unique[0]


def locate(
    state: ScreenState,
    *,
    id: Optional[str] = None,
    text: Optional[str] = None,
    contains: Optional[str] = None,
    node_type: Optional[str] = None,
    ocr: Optional[str] = None,
    ocr_re: Optional[str] = None,
    region: RegionSpec = None,
    clickable_only: bool = False,
    skip_inputs: bool = True,
    index: Optional[int] = None,
    strict: Optional[bool] = None,
    rel_pos: Optional[Tuple[float, float]] = None,
    intent: Optional[str] = None,
    disambiguator: Optional[Callable[[List[Match], str], Optional[Match]]] = None,
) -> Optional[Match]:
    """Resolves a target on `state` using priority: tree(id) -> tree(exact) -> tree(contains/type) -> ocr -> rel_pos."""
    if strict is None:
        strict = bool(get_config().get("guard", {}).get("strict_ambiguity", True))

    def eligible(n: UiNode) -> bool:
        if not n.enabled:
            return False
        if clickable_only and not n.clickable:
            return False
        if not _in_region(n.rel_x, n.rel_y, region):
            return False
        if node_type and node_type.lower() not in n.node_type.lower():
            return False
        if skip_inputs and not node_type and n.node_type in INPUT_TYPES:
            return False
        return True

    # 1. Resource ID match (most resilient across language/text changes)
    if id:
        needle = id.strip().lower()
        exact = [n for n in state.nodes if eligible(n) and n.node_id.lower() == needle]
        pool = exact or [n for n in state.nodes if eligible(n) and needle in n.node_id.lower()]
        pool.sort(key=lambda n: (0 if n.clickable else 1, n.index))
        picked = _pick_or_fail(
            [Match(n.cx, n.cy, n.label, "tree_id", node=n) for n in pool],
            index,
            strict,
            f"id={id!r}",
            intent=intent,
            disambiguator=disambiguator,
        )
        if picked:
            return picked

    # 2. Exact text / description / hint match
    if text:
        needle = text.strip().lower()
        exact = [
            n
            for n in state.nodes
            if eligible(n) and needle in (n.text.lower(), n.desc.lower(), n.hint.lower())
        ]
        exact.sort(key=lambda n: (0 if n.clickable else 1, n.index))
        picked = _pick_or_fail(
            [Match(n.cx, n.cy, n.label, "tree_text", node=n) for n in exact],
            index,
            strict,
            f"text={text!r}",
            intent=intent,
            disambiguator=disambiguator,
        )
        if picked:
            return picked

    # 3. Substring match on tree nodes (or pure node_type match)
    sub_needle = (contains or text or "").strip().lower()
    if sub_needle or node_type:
        pool = [
            n
            for n in state.nodes
            if eligible(n)
            and (
                not sub_needle
                or sub_needle in n.text.lower()
                or sub_needle in n.desc.lower()
                or sub_needle in n.hint.lower()
                or sub_needle in n.node_id.lower()
            )
        ]
        pool.sort(key=lambda n: (0 if n.clickable else 1, n.index))
        src = "tree_contains" if sub_needle else "tree_type"
        picked = _pick_or_fail(
            [Match(n.cx, n.cy, n.label, src, node=n) for n in pool],
            index,
            strict,
            f"contains={sub_needle!r} type={node_type!r}",
            intent=intent,
            disambiguator=disambiguator,
        )
        if picked:
            return picked

    # 4. On-device CoreVision NPU OCR match
    ocr_target = ocr or (text if state.tree_quality != "full" else None) or (contains if state.tree_quality != "full" else None)
    if (ocr_target or ocr_re) and state.ocr_lines:
        pat = re.compile(ocr_re, re.I) if ocr_re else None
        low_target = (ocr_target or "").strip().lower()
        ocr_hits: List[Match] = []
        for line in state.ocr_lines:
            if not _in_region(line.rel_x, line.rel_y, region):
                continue
            ok_hit = bool(pat.search(line.text)) if pat else (low_target in line.text.lower())
            if ok_hit:
                ocr_hits.append(Match(line.cx, line.cy, f'OCR:"{line.text}"', "ocr", ocr_line=line))
        picked = _pick_or_fail(
            ocr_hits,
            index,
            strict,
            f"ocr={ocr_target or ocr_re!r}",
            intent=intent,
            disambiguator=disambiguator,
        )
        if picked:
            return picked

    # 5. Explicit relative-position fallback (only when caller opted in)
    if rel_pos and len(rel_pos) == 2:
        rx = round(float(rel_pos[0]) * state.screen_w)
        ry = round(float(rel_pos[1]) * state.screen_h)
        return Match(rx, ry, f"rel({rel_pos[0]:.2f},{rel_pos[1]:.2f})", "rel_pos")

    return None
