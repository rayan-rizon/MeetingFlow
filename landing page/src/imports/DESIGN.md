# Design System Specification: The Obsidian Gilt

## 1. Overview & Creative North Star
**Creative North Star: "The Digital Atelier"**
This design system moves away from the "flat web" era into a realm of high-end editorial precision. It is designed to feel like a bespoke physical object—a luxury timepiece or a private gallery. We achieve this through **Atmospheric Depth**: breaking the rigid, boxed-in grid of traditional UI in favor of intentional asymmetry, layered translucency, and a sophisticated "dark-on-dark" palette. 

The goal is a "Power User" interface that feels "Apple-native"—effortless, quiet, and authoritative. We do not use borders to define space; we use light and material properties.

---

## 2. Color & Materiality
The palette is rooted in deep obsidian tones, punctuated by the surgical application of gold. 

### Core Palette
*   **Surface (The Void):** `#131313` (Base), `#0E0E0E` (Lowest).
*   **Primary (The Gilt):** `#F2CA50` (Primary) and `#D4AF37` (Container). Use this for high-intent actions only.
*   **Secondary (The Highlight):** `#FFF9EF`. Use for high-contrast text on dark backgrounds to ensure premium readability.

### The "No-Line" Rule
Standard 1px solid borders are strictly prohibited for layout sectioning. Content must be separated by:
1.  **Tonal Shifts:** Transitioning from `surface-container-low` to `surface-container-high`.
2.  **Negative Space:** Utilizing the `Spacing Scale` (specifically `8` to `12` units) to create breathing room.

### The Glass & Gradient Rule
To achieve a "Liquid Gold" feel, use subtle linear gradients for primary CTAs:
*   **CTA Gradient:** `linear-gradient(135deg, #F2CA50 0%, #D4AF37 100%)`.
*   **Glassmorphism:** For floating overlays (Modals, Nav bars), use `surface-container-highest` at 60% opacity with a `backdrop-blur` of 20px.

---

## 3. Typography: The Avenir Next Standard
We use **Avenir Next** (with **Inter** as a web fallback) for a clean, editorial, and highly legible look that feels Apple-native. To maintain a premium look, tracking (letter-spacing) should be tightened for large headings and opened slightly for small labels.

*   **Display (L/M/S):** Used for "Hero" moments. Tracking: `-0.02em`. Weight: 800 (Extra Bold).
*   **Headline (L/M/S):** Editorial headers. Tracking: `-0.01em`. Weight: 700.
*   **Title (L/M/S):** Component-level headers. Weight: 600.
*   **Body (L/M/S):** Reading comfort. Tracking: `+0.01em`. Line-height: 1.6.
*   **Label (M/S):** Metadata and caps. Tracking: `+0.05em`. Weight: 700.

---

## 4. Elevation & Depth
Depth is not a shadow; it is a physical layer of "Frosted Obsidian."

### The Layering Principle
Stack tiers to define importance:
*   **Base Layer:** `surface` (#131313)
*   **Section Layer:** `surface-container-low` (#1C1B1B)
*   **Card Layer:** `surface-container-high` (#2A2A2A)

### Ambient Shadows
Avoid black shadows. Use a "Tinted Glow" for floating elements:
*   **Shadow:** `0px 20px 40px rgba(0, 0, 0, 0.4), 0px 0px 15px rgba(212, 175, 55, 0.05)`. This subtle gold tint makes the element feel like it’s reflecting light from the "Gilt" accents.

### The "Ghost Border" Fallback
Where separation is functionally required (e.g., input fields), use a **Ghost Border**: `outline-variant` (#4D4635) at 20% opacity. It should be felt, not seen.

---

## 5. Component Logic

### Buttons (The Statement Pieces)
*   **Primary:** Gradient fill (`primary` to `primary-container`), black text (`on-primary`). Radius: `lg` (1rem).
*   **Secondary (Glass):** `surface-container-highest` at 40% opacity + `backdrop-blur`. 0.5px "Ghost Border" in Gold (#D4AF37).
*   **Tertiary:** No background. `primary` text. Weight: 700.

### Input Fields (The Precision Tools)
*   **Background:** `surface-container-lowest`. 
*   **Border:** None, until focus.
*   **Focus State:** A 1px "Ghost Border" in `primary` with a subtle outer glow.
*   **Radius:** `md` (0.75rem).

### Cards & Lists
*   **Forbidden:** Divider lines. 
*   **Mandatory:** Use `surface-container-high` for the card body. 
*   **Interactive Cards:** On hover, shift background to `surface-container-highest` and apply the "Ambient Shadow."

### Contextual Components: "The Aura"
*   **Aura Glows:** For high-end data visualization or hero sections, use large, low-opacity radial gradients of `primary` (#D4AF37) at 5% opacity in the background to create a sense of "light source" behind the content.

---

## 6. Do’s and Don’ts

### Do
*   **DO** use `surface-bright` for hover states on dark containers.
*   **DO** use `title-lg` for card titles to maintain an editorial hierarchy.
*   **DO** lean into "Vertical White Space." If a section feels cramped, double the spacing token (e.g., move from `8` to `16`).
*   **DO** use `secondary` (#FFF9EF) for body text to reduce eye strain against the obsidian background.

### Don't
*   **DON'T** use pure white (#FFFFFF). It breaks the "premium" dark-mode immersion.
*   **DON'T** use 100% opaque gold borders. They appear "cheap" and "yellow." Always use them at 20-40% opacity or as subtle gradients.
*   **DON'T** use standard "drop shadows." If it doesn't look like light hitting a physical surface, it doesn't belong here.
*   **DON'T** use dividers. If you need a line, use a 12px gap of `surface-container-lowest` instead.