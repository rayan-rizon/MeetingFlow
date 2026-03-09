# Antigravity: UI/UX Rules & Accessibility Standards

These rules define the design system and user experience principles for **Antigravity** across macOS and Windows simultaneously. All design and development work must align with these standards to ensure a premium, accessible, and high-performance product.

---

## 1. Core Design Philosophy

| Principle | Description |
| :--- | :--- |
| **Stealth & Subtlety** | The UI must remain unobtrusive during use. It should be easily accessible to the user but invisible or non-distracting to others on a video call. This is done with transparent panels (`AllowsTransparency` / `.hudWindow`). |
| **Mac/Windows-Native Identity** | Leverage systemic materials and behaviors so the app feels like a first-party utility on both Operating systems. |

---

## 2. Visual Language

### macOS Specifics
- **Backgrounds**: Use `NsVisualEffectView` with `.behindWindow` materials for transparency and depth.
- **Typography**: San Francisco (SF Pro). Primary.

### Windows Specifics
- **Backgrounds**: Use raw Alpha or Desktop Window Manager (DWM) Acrylic blur brushes to enforce native Windows 11 aesthetics. 
- **Typography**: Segoe UI Variable.

---

## 3. Interaction Design

### Hotkey-First Navigation
- Primary interactions (Show/Hide, Trigger AI) **must** have customizable global hotkeys.
- Works regardless of currently focused window (global keyboard hook patterns via P/Invoke on Windows, CGEventTap on macOS).

---

## 4. Motion & Animation

> [!TIP]
> Always respect `prefers-reduced-motion` or the OS equivalent animation settings. If enabled, all animations must be replaced with simple opacity fades or removed.

### Principles:
1. **Pulse Animation**: Instead of loaders, smoothly pulse alpha/opacity scales to indicate background audio capturing or inference.
2. **Smooth Transitions**: Stagger entries during the appearance of UI overlays or settings menus (typically ~150-250ms).

---

## 5. Layout Guidelines

- **Overlay Positioning**: Support tracking specific remote meeting applications such that the overlay bounds sit neatly over chat windows or unused spaces.
- **Responsive**: Transcripts must expand gracefully depending on line length up to constrained character max limits, dropping older lines smoothly dynamically.
