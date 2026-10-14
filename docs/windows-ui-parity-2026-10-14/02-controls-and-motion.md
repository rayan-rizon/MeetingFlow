# Buttons, hover, animation and Windows translation

Exact source constants take precedence over approximate visual judgments. These are source-confirmed unless explicitly marked observed. Stills prove appearance, not frame timing, and no animation performance recording was made.

## Shared motion scale

Owner: `Sources/MeetingFlow/UI/Components/OverlayMotion.swift`.

| Token | Value | Use |
|---|---:|---|
| micro | 80 ms | sequence beat |
| quick | 150 ms | status/thinking text swaps |
| fast | 280 ms | icon swap, card/window resize |
| medium | 350 ms | panel close, settled previous answer, expanding question list |
| slow | 400 ms | skeleton/content reveal, panel open |
| wordReveal | 350 ms | new words resolve immediately in place |
| swapDistance | 4 pt | old text exits up, new text enters from below |
| enterDistance | 8 pt | card/row reveal |
| swapBlur | 2 pt | incoming reveal / outgoing text swap |
| badgeScale | .92 | small element starts near finished size |
| surface curve | cubic-bezier(.22,1,.36,1) | fast initial response, soft landing |
| swap curve | ease-in-out | cross-state swap |
| press spring | response .20, dampingFraction 1 | critically damped, no overshoot |
| hover spring | response .25, dampingFraction 1 | critically damped, no wobble |

SwiftUI response/damping values are not literal Windows animation Duration. A Windows critically damped spring or sampled equivalent should be compared perceptually; copying `.20` into an unrelated easing formula does not establish parity.

## Transition contracts

- **textSwap:** opacity 0 + blur 2 + Y +4 on insertion; leaves at Y -4 with matching blur. 150 ms in-place ease-in-out.
- **revealRise:** new content arrives from Y +8, blur 2, opacity 0; outgoing content simply fades. Avoid large travel for dense reading UI.
- **arrive:** live row starts Y -8 with blur 2, delayed 80 ms, 280 ms ease-in-out; removal is immediate identity so committing a live row never shows duplicate text.
- **crossBlur:** opacity + blur without travel for skeleton → text in the same slot.
- **badge:** opacity + scale .92; small controls never inflate from zero.
- **smoothHeight:** frame only, 280 ms surface curve, top aligned/clipped. Content lays out at its full final size; no line wrapping tween or whole-text fade. Ignore changes ≤.5 pt. Under reduced motion, assign directly.

## Control recipes

| Control | Rest / enabled | Hover | Press | Other states |
|---|---|---|---|---|
| Start/Stop Meeting | orange Start, red Stop, white label, capsule | scale 1.02 while not Starting; .25 response critical spring; play/stop symbol uses hover-triggered bounce unless reduced motion | shared bar press scale .95, .20 response | Starting… progress, repeat input disabled; timer/Pause only live |
| Bar Sign in | primary action with brand fill | scale 1.03 | bar press style when applied | auth restore loading vs signed out distinctly |
| Settings gear | circular glass, neutral icon | scale 1.05, ease-out 120 ms | shared bar press style | popover anchored to gear; Mac has no decorative gear spin |
| Control-bar Settings action rows | 13 medium semantic-color label; 16-point icon column; 10 × 5 padding; continuous radius 8 | primary-color wash: dark .08 / light .045 fill plus .06 stroke at .5 point; neutral label/icon color remains unchanged | no scale or color inversion | 100 ms ease-out; Reduce Motion disables the hover interpolation; full row stays clickable |
| New Session / Show-Hide / Profile | neutral glass capsules with explicit text | paint/reflective change; retain stable hit target | shared bar press .95 | selected/visible/profile label reflects real state |
| Minimize/Expand | small circular affordance | uses source-defined highlight/spring | shared press behavior | collapse native window; no hidden oversized hit rectangle |
| Transcript actions | circular readable icon; active uses semantic tint | **no scaling**; paint only: 150 ms surface entering, 280 ms ease-out leaving | scale .92, .20 critical spring | disabled Copy/Search/Clear dim to .4; lock capture remains explained |
| Report Copy/Export/Dismiss | 30 × 30 target, 12 semibold glyph | semantic circle fill .14 + icon color, .25 critical spring | .92, .20 critical spring | success/failure symbol replacement, tooltip/accessibility label |
| Refine-answer chips | capsule, intent icon/text | 1.02 and accent border | .96, .20 critical spring | enabled iff access + cooldown; disabled describes wait; intent generation replaces chip row |
| Neutral settings pill | 13 medium, 12 horizontal/6 vertical, about 28 high | no bespoke hover animation in PillButtonStyle; platform Menu has native feedback | opacity .70 | disabled .45; destructive text red |
| Prominent settings pill | direct #FF5500 fill, white label, same geometry | no bespoke hover in style | opacity .78 | disabled .45; preserve one clear primary action per form area |
| PillPicker | selected text + trailing paired chevrons, capsule; width usually 200 | native menu handling, not an invented spring | opens native menu | checked selected option; locked options listed/disabled; keyboard focus and accessibility value |
| Settings sidebar row | 14 medium text, 20-point icon column, 40-point minimum, 12-point list inset; selected glass capsule | primary .045 fill + .07 stroke, .5 point, 160 ms ease-out; selection uses a shared pill surface | pointer press .992 over 140 ms; matched selection spring mass 1/stiffness 500/damping 44 | full-row hit target; keyboard/focus state visible; atomic detail replacement + top reset; section reveal 200 ms, 6-point rise, .65→1 opacity, 25 ms stagger capped at 3; no pointer motion under keyboard/Reduce Motion |
| History row | radius 12, 10 horizontal/9 vertical padding | primary .06 fill | selects async session | selected blue .18 dark/.12 light + 3-wide leading accent; 160 ms ease-in-out selection |
| History Delete | 34 round target, secondary outline trash | red fill .15, red filled trash icon | opens confirmation | cancel preserves session; delete irreversible |
| Auth field | flat inset surface, icon, secure/show control | field focus uses orange stroke/icon, not hover glow | standard field focus | keyboard ordering, explicit secure toggle, strength feedback only with text |

Pill fill: white .12 / black .07 in dark/light; stroke white .14 / black .12, .8 width. Do not round every WinUI control to radius 8 and call it a pill. A capsule radius is half the control height. Keep the clickable geometry at least the painted geometry; hover transforms must not move the hit-test boundary under a stationary pointer.

## Screen motion details

| Surface/state | Current Mac implementation |
|---|---|
| Native panel show/hide/resize | frame + surface 280 ms same surface curve, anchored top; transcript transition Y -12 + opacity; reduced motion identity |
| Bar minimize | same 280 ms frame token; fade + near-full-size transition (.92 minimized/.96 expanded) |
| Active answer appearance | 400 ms surface reveal; skeleton handoff 400 ms ease-in-out, skeleton exit 150 ms fade |
| Streaming words | appended/revised runs readable immediately at opacity ≥.15; cubic ease-out resolves opacity to 1 and blur 1.2→0 over 350 ms; stable runs unchanged |
| Thinking phrases | hold 1.6 seconds, 150 ms text swap, stop at final phrase |
| Thinking shimmer | 1.8-second sweep, band max(28,35% label width), up to 30 fps |
| Skeleton | 1.4-second sweep, 80 ms phase spacing between lines, widths 1/.9/.62; decorative/accessibility-hidden |
| Refine row arrival | spring stiffness 280/damping 22, 40 ms per-chip stagger, bottom move + fade |
| Transcript auto-follow | source-specific scroll transactions; incoming row/height motion separate; disabled for search/pins |
| Report replacement | opacity + scale .97, spring response .5/damping .8 |
| Report section entrance | 500 ms surface; section step stagger 50 ms; Y 10 + blur 2 + fade |
| Report ring | 900 ms surface, 120 ms delay; arcs only rotate, text stationary |
| Report integer tiles | 700 ms numericText + 150 ms delay; accessibility reports actual final value |
| Report category bars | 700 ms surface, 250 ms + row stagger delay; min rendered width 8 |
| Report expanded questions | 350 ms surface + revealRise for rows |
| Report reduced motion | sections plain 200 ms fade; counters/ring/bars directly final; no offsets/blur |
| Settings destination | outgoing detail is replaced atomically; pointer-selected visible sections enter over 200 ms (6-point rise, .65→1 opacity, max 75 ms stagger); keyboard/reduced motion skips the entrance |
| History Transcript/Report tab | spring response .3/damping .8, selected underline blue |
| Billing interval | matched capsule selection, smooth 320 ms; card prices numericText and smooth 280 ms; annual line enters top/fade |
| Usage progress | 400 ms ease-in-out; cap fraction 0–1 |
| Preflight refresh | one 360° rotation over 600 ms linear; completed icon 200 ms ease-out; hold 900 ms; reset 200 ms ease-in-out |
| Auth entrance | hero spring response .6/damping .82 delayed 50 ms; logo .85→1, text Y 8→0; card Y 12→0 delayed 140 ms |
| Auth mode change | spring .3/.86; sign-up fields enter from top + fade; reduced motion removes travel/spring |
| Onboarding step | directional ±400 pt travel + opacity; spring .42/.86; bottom nav stays fixed |
| Onboarding dots | current 24 vs 8 width, spring .35/.8 |
| Companion copied | spring .3/.7, success label/tint, reset after 2 seconds |
| Screen insight tab/status | 180 ms ease-in-out; dismissal 200 ms; handle hover 120 ms ease-in-out |
| Overlay Clear feedback | Clear icon/feedback transition; Undo window 5 seconds |

Several Mac components declare Reduce Motion, but it is not consistently consulted by every hover/loop. Windows should honor its OS/app motion preference throughout the reusable animation helpers, while retaining readable state feedback. This is an intentional accessibility correction, not a reason to reproduce an oversight.

## Tokens and platform mapping

| Meaning | Mac token | Windows starting point |
|---|---|---|
| Brand | #FF5500 | same semantic primary brush |
| Soft orange | dark #FF9D5C, light #C43C00 | adaptive accent brush |
| Success | dark #34D399, light #059669 | status brush, plus text/icon |
| Warning | dark #FBBF24, light #B45309 | warning brush |
| Danger | dark #F87171, light #DC2626 | error/destructive brush |
| Recording stop | dark #EE2B2B, light #DC2626 | explicit stop-action brush |
| Info | dark #7DD3FC, light #0369A1 | info/selected transcript semantic brush |
| Borders | dark white .12, light black .08 | adaptive stroke; do not tint every separator |
| Overlay opacity | material/tint weighting .5–1, solid text | opacity on backdrop brushes only |
| Reduce transparency | opaque system window surface | opaque themed brush, no simulated glass |
| Font | SF Pro/system rounded where specified | Segoe UI Variable; tune baseline, x-height, weight and line breaks |
| Monospace values/code | system monospaced | Cascadia Mono/Consolas; ensure fallback coverage |
| Symbols | SF Symbols | Fluent vector symbols; preserve semantic meaning, weight and optical footprint |

Windows translation sequence: build brush/motion tokens → reusable capsule/circle styles → shell sizing/focus → state templates → streaming/scroll behavior → report hierarchy → settings layouts → accessible keyboard/navigation checks. Use Composition for cheap opacity/translation/scale effects, but keep the actual hit region stable and reset base values after canceled/restarted animations. WinUI XAML and Composition opacity should not compete for the same surface. Bind one source of visibility truth.

Exact color/glass parity is limited by OS material algorithms, wallpaper and capture/compositing. Judge text contrast, surface separation, hierarchy and state fidelity first. A fixed dark texture is not equivalent to material that adapts to the background.
