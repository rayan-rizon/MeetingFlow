# Meeting Flow — Web Control Surface

This is the Next.js web application for Meeting Flow, providing the commercial and setup layer for the product.

## Product Context
The web app is NOT the product runtime. It handles:
- **Authentication**: Email/Password or Google via Supabase Auth.
- **Account Workspace**: User-specific profile and billing management.
- **Setup Management**: Configuring meeting context (role, company, resume) which is then synced to the native apps.
- **Billing**: Membership and plan limits through Stripe (via Supabase Edge Functions).
- **Distribution**: Providing download links for native macOS and Windows clients.

## Tech Stack
- **Framework**: Next.js 15 (App Router)
- **Styling**: Tailwind CSS
- **Database/Auth**: Supabase (via `@supabase/ssr`)
- **Icons**: Lucide React

## Getting Started

Run from root directory:
```bash
npm install
npm run dev
```

Or run from the `web/` directory directly:
```bash
cd web
npm install
npm run dev
```

## Setup
Ensure you have the required environment variables in `.env` (copy from `.env.example`).
