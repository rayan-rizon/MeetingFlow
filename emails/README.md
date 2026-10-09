# Meeting Flow transactional email design

The React Email component in `transactional.mjs` defines the shared layout for billing, credits, and hosted authentication emails. Color roles live in `tokens.mjs`. Images use stable, public Supabase Storage URLs; they contain no recipient identifiers.

```sh
npm ci --prefix emails
npm --prefix emails run build
deno run --allow-write scripts/generate-email-templates.ts
deno test supabase/functions/_shared/lifecycle-email.test.ts
```

The build exports `email-shell.generated.ts`. The Edge renderer inserts escaped dynamic values into this precompiled HTML without bundling React into the worker. Do not edit the generated shell or hosted HTML directly. Auth template variables enter the generator as props and remain compatible with Supabase Go templates.

Templates use inline pixel styles, table layout, image dimensions, a hidden preview, one heading, decorative image alt text, and React Email’s Outlook button padding. Layout and contrast do not depend on media queries or downloaded fonts. Real email clients can still force color transformations or block images; text and primary links remain functional.
