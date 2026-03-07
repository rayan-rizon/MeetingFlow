# Antigravity: UI/UX Rules & Accessibility Standards

These rules define the design system and user experience principles for **Antigravity**, a macOS-native AI interview companion. All design and development work must align with these standards to ensure a premium, accessible, and high-performance product.

---

## 1. Core Design Philosophy

| Principle | Description |
| :--- | :--- |
| **Stealth & Subtlety** | The UI must remain unobtrusive during use. It should be easily accessible to the user but invisible or non-distracting to others on a video call. |
| **Response Speed** | Feedback must be immediate. Visual indicators should signal state changes (e.g., transcribing, thinking) in <100ms. |
| **Mac-Native Identity** | Leverage systemic materials and behaviors so the app feels like a first-party utility. |

---

## 2. Visual Language

### macOS Vibrancy & Materials
- **Backgrounds**: Use `NSVisualEffectView` with `.behindWindow` or `.hudWindow` materials for transparency and depth.
- **Opacity Controls**: Provide user-adjustable transparency for overlay windows (default 85%).
- **Corner Radius**: Standardized at `12pt` for main panels and `8pt` for smaller tooltips/cards.

### Typography
- **Primary Font**: San Francisco (SF Pro). No custom fonts unless explicitly requested.
- **Hierarchy**:
  - **Headers**: SF Pro Display Semibold, 16-18pt.
  - **AI Responses**: SF Pro Text Regular/Medium, 14pt (optimized for readability).
  - **Metadata**: SF Pro Text Light/Italic, 11pt.

### Color Palette (Semantic)
- **Primary**: System Accent Color (Blue or user preference).
- **AI Insights**: `.systemIndigo` or `.systemPurple` to distinguish from system text.
- **Success/On**: `.systemGreen`.
- **Warning/Off**: `.systemRed`.

---

## 3. Interaction Design

### Hotkey-First Navigation
- Primary interactions (Show/Hide, Trigger AI) **must** have customizable global hotkeys.
- Visual confirmation of hotkey activation should be subtle (e.g., a slight window pulse or menu bar icon change).

### Mouse & Feedback
- Hover states must use smooth transitions (200ms) with a slight background tint change.
- Loading states (AI Thinking) should use a subtle pulse animation rather than traditional spinning loaders.

---

## 4. Motion & Animation

> [!TIP]
> Always respect `prefers-reduced-motion`. If enabled, all animations must be replaced with simple opacity fades or removed.

### Principles:
1. **Staggered Entries**: List items (transcriptions) should slide in from the bottom with a slight stagger (50ms interval).
2. **Spring Timing**: Use `interpolatingSpring` (SwiftUI) or GSAP's `power2.out` for natural-feeling movement.
3. **Audio Pulse**: Use a reactive waveform or glowing circle to indicate active audio capture. Energy-based scaling should be damped to avoid jitter.

---

## 5. Accessibility (WCAG 2.1 AA)

### Contrast Standards
- **Normal Text**: Minimum contrast ratio of **4.5:1** against the background.
- **Interactive Elements**: Maintain a minimum size of **24x24pt** for click areas.

### Assistive Technologies
- **VoiceOver**: All buttons must have descriptive `accessibilityLabel` strings.
- **Dynamic Type**: Text must scale gracefully if the user increases system-wide font sizes.
- **Focus Management**: Clear visual focus rings must be present when navigating via keyboard.

---

## 6. Layout Guidelines

- **Overlay Positioning**: Support "Sticky" corners (Top-Left, Top-Right) with snap-to-edge behavior.
- **Safe Zones**: Ensure the UI does not overlap with common video conferencing controls (Zoom/Teams/Meet taskbars).
- **Responsive Sizing**: The UI should adapt between a "Compact" (transcription only) and "Expanded" (AI detailed response) state.

---

> [!IMPORTANT]
> Any deviation from these rules requires UX lead approval and must be documented in the feature's architecture notes.
