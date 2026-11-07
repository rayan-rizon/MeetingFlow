import { build } from "esbuild";
import { chromium } from "playwright";
import { expect } from "@playwright/test";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const stubs = {
  "next/navigation": `export function useRouter() { return { push: p => window.routes.push(p), replace: p => window.routes.push(p) }; }`,
  "next/link": `import React from 'react'; export default function Link({href, children, ...props}) { return <a href={href} {...props}>{children}</a>; }`,
  "next/image": `import React from 'react'; export default function Image({fill, unoptimized, priority, ...props}) { return <img {...props}/>; }`,
  "@/lib/basic-sync-client": `export async function basicSyncRpc(name, userId, args) { window.calls.push({name, userId, args}); const response = window.responses.shift(); if (!response) throw new Error('Unexpected RPC'); if (response.throw) throw new Error(response.throw); return response; }`,
};
const bundle = await build({
  stdin: {
    contents: `import React from 'react'; import {createRoot} from 'react-dom/client'; import {ProfilesSyncEditor} from './app/dashboard/profiles/profiles-sync-editor';
    const root = createRoot(document.getElementById('root')); let key = 0;
    window.mount = props => { window.calls = []; window.routes = []; window.responses = []; root.render(<ProfilesSyncEditor key={++key} userId="account-a" allowedModels={["openai/gpt-6-luna", "anthropic/claude-haiku-5.5", "deepseek/deepseek-v4.1-flash", "z-ai/glm-5.3-flash", "anthropic/claude-sonnet-5.5"]} initialRows={[]} initialError={null} {...props}/>); };`,
    resolveDir: root,
    loader: "tsx",
  },
  bundle: true,
  write: false,
  platform: "browser",
  format: "iife",
  jsx: "automatic",
  define: { "process.env.NODE_ENV": '"development"' },
  plugins: [
    {
      name: "editor-boundaries",
      setup(builder) {
        builder.onResolve(
          {
            filter:
              /^(next\/(navigation|link|image)|@\/lib\/basic-sync-client)$/,
          },
          (args) => ({ path: args.path, namespace: "stub" }),
        );
        builder.onLoad({ filter: /.*/, namespace: "stub" }, (args) => ({
          contents: stubs[args.path],
          loader: "tsx",
          resolveDir: root,
        }));
      },
    },
  ],
});
const server = createServer((req, res) => {
  res.setHeader(
    "Content-Type",
    req.url === "/bundle.js" ? "text/javascript" : "text/html",
  );
  res.end(
    req.url === "/bundle.js"
      ? bundle.outputFiles[0].contents
      : '<div id="root"></div><script src="/bundle.js"></script>',
  );
}).listen(0, "127.0.0.1");
await once(server, "listening");
const browser = await chromium.launch({ headless: true });
const record = {
  record_key: "profile:one",
  revision: 3,
  deleted: false,
  payload: {
    id: "one",
    profileName: "Engineer",
    meetingType: "Interview",
    resumeText: "Original resume",
    interviewLanguage: "en",
  },
};
let passed = 0;
async function check(name, props, run) {
  const page = await browser.newPage();
  page.setDefaultTimeout(10000);
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  try {
    await page.goto(`http://127.0.0.1:${server.address().port}`);
    await page.waitForFunction(() => Boolean(window.mount));
    await page.evaluate((props) => window.mount(props), props);
    await expect(page.getByText("Cloud sync", { exact: true })).toBeVisible();
    await run(page);
    expect(errors).toEqual([]);
    console.log(`PASS ${name}`);
    passed++;
  } finally {
    await page.close();
  }
}
async function respond(page, ...responses) {
  await page.evaluate(
    (responses) => window.responses.push(...responses),
    responses,
  );
}
async function calls(page) {
  return page.evaluate(() => window.calls);
}
const editor = {
  initialRows: [record],
  mode: "editor",
  profileKey: record.record_key,
};
const nameInput = (page) =>
  page.getByPlaceholder("e.g. Senior Frontend at Stripe");
try {
  await check("models match the app and plan access", {allowedModels: ["openai/gpt-6-luna", "anthropic/claude-haiku-5.5", "deepseek/deepseek-v4.1-flash", "z-ai/glm-5.3-flash"]}, async page => {
    await page.getByRole("combobox", {name: "Answer model", exact: true}).click();
    for (const name of ["GPT-6 Luna", "Claude Haiku 5.5", "DeepSeek V4.1 Flash", "GLM 5.3 Flash"]) {
      await expect(page.getByRole("option", {name, exact: true})).toBeEnabled();
    }
    await expect(page.getByRole("option", {name: /Claude Sonnet 5.5/})).toBeDisabled();
    await expect(page.getByRole("option", {name: "DeepSeek V4 Flash", exact: true})).toHaveCount(0);
  });
  await check("refresh displays the latest saved model", {}, async page => {
    await respond(page, {data: [{record_key: "setting:selectedModel", revision: 4, deleted: false, payload: {value: "anthropic/claude-haiku-5.5"}}], error: null});
    await page.getByRole("button", {name: "Refresh", exact: true}).click();
    await expect(page.getByRole("combobox", {name: "Answer model", exact: true})).toContainText("Claude Haiku 5.5");
  });
  await check("deleted preference falls back without restoring its stale value", {initialRows: [{record_key: "setting:selectedModel", revision: 2, deleted: true, payload: {value: "anthropic/claude-haiku-5.5"}}]}, async page => {
    await expect(page.getByRole("combobox", {name: "Answer model", exact: true})).toContainText("GPT-6 Luna");
    expect(await calls(page)).toEqual([]);
  });
  await check("saved unsupported model never displays a different model", {initialRows: [{record_key: "setting:selectedModel", revision: 5, deleted: false, payload: {value: "legacy/model"}}]}, async page => {
    await expect(page.getByRole("combobox", {name: "Answer model", exact: true})).toContainText("legacy/model");
    expect(await calls(page)).toEqual([]);
  });
  await check("answer preferences save with existing profile fields", {...editor, initialRows: [{...record, payload: {...record.payload, simpleLanguage: true, answerPreferences: {format: "Talking points", delivery: "Conversational", contextScope: "Current question", missingDetails: "Ask me first"}}}]}, async page => {
    await expect(page.getByRole("combobox", {name: "Answer format", exact: true})).toContainText("Key points");
    await expect(page.getByRole("combobox", {name: "Answer delivery", exact: true})).toContainText("Natural tone");
    await expect(page.getByRole("switch", {name: "Use simple language"})).toHaveCount(0);
    await expect(page.getByRole("switch", {name: "Use bullet points"})).toBeDisabled();
    await page.getByRole("combobox", {name: "Conversation context", exact: true}).click();
    await page.getByRole("option", {name: "Remember this conversation", exact: true}).click();
    await respond(page, {data: {...record, revision: 4}, error: null});
    await page.getByRole("button", {name: "Save", exact: true}).click();
    await expect.poll(async () => (await calls(page)).length).toBe(1);
    const payload = (await calls(page))[0].args.p_payload;
    expect(payload.answerPreferences).toEqual({format: "Talking points", delivery: "Conversational", contextScope: "Conversation", missingDetails: "Ask me first"});
    expect(payload.simpleLanguage).toBe(true);
    expect(payload.resumeText).toBe("Original resume");
  });
  await check(
    "save preserves revision, payload and account",
    editor,
    async (page) => {
      await nameInput(page).fill("Updated engineer");
      await respond(page, { data: { ...record, revision: 4 }, error: null });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect(
        page.getByRole("button", { name: "Save", exact: true }),
      ).toBeDisabled();
      const [call] = await calls(page);
      expect(call).toEqual({
        name: "write_basic_sync",
        userId: "account-a",
        args: {
          p_key: "profile:one",
          p_expected_revision: 3,
          p_deleted: false,
          p_payload: { ...record.payload, profileName: "Updated engineer" },
        },
      });
    },
  );
  await check(
    "discard restores saved text and unsaved drafts return to list",
    editor,
    async (page) => {
      await nameInput(page).fill("Discard me");
      await page.getByRole("button", { name: "Discard", exact: true }).click();
      await expect(nameInput(page)).toHaveValue("Engineer");
      expect(await calls(page)).toEqual([]);
      await page.evaluate(() =>
        window.mount({
          mode: "editor",
          initialDraft: {
            id: "new",
            profileName: "New",
            meetingType: "Interview",
          },
        }),
      );
      await page.getByRole("button", { name: "Discard", exact: true }).click();
      expect(await page.evaluate(() => window.routes)).toEqual([
        "/dashboard/profiles",
      ]);
    },
  );
  await check(
    "new profile save redirects to persisted profile",
    { mode: "editor", initialDraft: { ...record.payload, id: "new" } },
    async (page) => {
      await respond(page, {
        data: { ...record, record_key: "profile:new", revision: 1 },
        error: null,
      });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect
        .poll(() => page.evaluate(() => window.routes))
        .toEqual(["/dashboard/profiles/new"]);
      expect((await calls(page))[0].args.p_expected_revision).toBe(0);
    },
  );
  await check(
    "delete requires confirmation and sends a tombstone",
    editor,
    async (page) => {
      await page
        .getByRole("button", { name: "Delete profile", exact: true })
        .click();
      expect(await calls(page)).toEqual([]);
      await page.getByRole("button", { name: "Cancel", exact: true }).click();
      await expect(
        page.getByRole("button", { name: "Confirm Delete" }),
      ).toHaveCount(0);
      await page
        .getByRole("button", { name: "Delete profile", exact: true })
        .click();
      await respond(page, {
        data: { ...record, deleted: true, revision: 4 },
        error: null,
      });
      await page.getByRole("button", { name: "Confirm Delete" }).click();
      await expect
        .poll(() => page.evaluate(() => window.routes))
        .toEqual(["/dashboard/profiles"]);
      expect((await calls(page))[0].args).toEqual({
        p_key: "profile:one",
        p_expected_revision: 3,
        p_deleted: true,
        p_payload: {},
      });
    },
  );
  for (const code of ["40001", "PT409"]) {
    await check(
      `conflict ${code}: local retry uses latest revision`,
      editor,
      async (page) => {
        await nameInput(page).fill("Local draft");
        await respond(
          page,
          { error: { code, message: "Conflict" } },
          {
            data: [
              {
                ...record,
                revision: 7,
                payload: { ...record.payload, profileName: "Cloud draft" },
              },
            ],
            error: null,
          },
        );
        await page.getByRole("button", { name: "Save", exact: true }).click();
        await expect(
          page.getByRole("region", { name: "Review conflicting versions" }),
        ).toBeFocused();
        await expect(nameInput(page)).toBeDisabled();
        await respond(page, { data: { ...record, revision: 8 }, error: null });
        await page
          .getByRole("button", { name: "Keep my local version" })
          .click();
        await expect(
          page.getByRole("region", { name: "Review conflicting versions" }),
        ).toHaveCount(0);
        expect((await calls(page))[2].args.p_expected_revision).toBe(7);
        expect((await calls(page))[2].args.p_payload.profileName).toBe(
          "Local draft",
        );
      },
    );
  }
  await check(
    "cloud conflict choice replaces draft without writing",
    editor,
    async (page) => {
      await nameInput(page).fill("Local draft");
      await respond(
        page,
        { error: { code: "40001" } },
        {
          data: [
            {
              ...record,
              revision: 7,
              payload: { ...record.payload, profileName: "Cloud draft" },
            },
          ],
          error: null,
        },
      );
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await page.getByRole("button", { name: "Use cloud version" }).click();
      await expect(nameInput(page)).toHaveValue("Cloud draft");
      expect(await calls(page)).toHaveLength(2);
    },
  );
  await check(
    "save error preserves dirty draft for retry",
    editor,
    async (page) => {
      await nameInput(page).fill("Keep my edits");
      await respond(page, {
        error: { code: "503", message: "Temporarily unavailable" },
      });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect(page.getByRole("status")).toContainText(
        "Temporarily unavailable",
      );
      await expect(nameInput(page)).toHaveValue("Keep my edits");
      await expect(
        page.getByRole("button", { name: "Save", exact: true }),
      ).toBeEnabled();
    },
  );
  await check(
    "failed load recovers after refresh",
    { initialError: "Connection lost" },
    async (page) => {
      await expect(
        page.getByRole("heading", { name: "Profiles couldn’t load" }),
      ).toBeVisible();
      await respond(page, { data: [record], error: null });
      await page.getByRole("button", { name: "Try again" }).click();
      await expect(
        page.getByRole("heading", { name: "Engineer", exact: true }),
      ).toBeVisible();
      expect((await calls(page))[0].name).toBe("read_basic_sync");
    },
  );
  await check(
    "refresh preserves dirty profile and its base revision",
    editor,
    async (page) => {
      await nameInput(page).fill("Keep local");
      await respond(page, { data: [{ ...record, revision: 8 }], error: null });
      await page.getByRole("button", { name: "Refresh", exact: true }).click();
      await expect(
        page.getByRole("button", { name: "Synced", exact: true }),
      ).toBeVisible();
      await expect(nameInput(page)).toHaveValue("Keep local");
      await respond(page, { data: { ...record, revision: 9 }, error: null });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect.poll(async () => (await calls(page)).length).toBe(2);
      expect((await calls(page))[1].args.p_expected_revision).toBe(3);
    },
  );
  await check(
    "preference edit blocks refresh and remounts after save",
    {},
    async (page) => {
      await page
        .getByRole("combobox", { name: "Answer model", exact: true })
        .click();
      await page
        .getByRole("option", { name: "DeepSeek V4.1 Flash" })
        .click();
      await expect(
        page.getByRole("button", { name: "Refresh", exact: true }),
      ).toBeDisabled();
      await respond(page, {
        data: {
          record_key: "setting:selectedModel",
          revision: 1,
          payload: { value: "deepseek/deepseek-v4.1-flash" },
          deleted: false,
        },
        error: null,
      });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect(
        page.getByText("Preferences synced", { exact: true }),
      ).toBeVisible();
      expect((await calls(page))[0].args.p_payload).toEqual({
        value: "deepseek/deepseek-v4.1-flash",
      });
    },
  );
  await check(
    "context tabs retain separate text values",
    editor,
    async (page) => {
      await page
        .getByPlaceholder("Include education, career history", { exact: false })
        .fill("Resume edit");
      await page.getByRole("tab", { name: "Job Description" }).click();
      await page
        .getByPlaceholder("Paste the job description", { exact: false })
        .fill("Job edit");
      await page.getByRole("tab", { name: "CV / Resume" }).click();
      await expect(
        page.getByPlaceholder("Include education, career history", {
          exact: false,
        }),
      ).toHaveValue("Resume edit");
    },
  );
  await check(
    "meeting context fields preserve sibling values",
    editor,
    async (page) => {
      await page
        .getByRole("combobox", { name: "Meeting type", exact: true })
        .click();
      await page
        .getByRole("option", { name: "Client / Support Call", exact: true })
        .click();
      await expect(
        page.getByText("Client calls use plain, clear prose.", {
          exact: false,
        }),
      ).toBeVisible();
      await expect(
        page.getByRole("switch", { name: "Use bullet points" }),
      ).toHaveCount(0);
      await page
        .getByRole("tab", { name: "Meeting Goal", exact: true })
        .click();
      await page
        .getByPlaceholder("Enter goal content for this conversation...")
        .fill("Resolve issue");
      await page.getByRole("tab", { name: "Agenda & Topics" }).click();
      await page
        .getByPlaceholder("Enter agenda content for this conversation...")
        .fill("Account access");
      await page
        .getByRole("tab", { name: "Meeting Goal", exact: true })
        .click();
      await expect(
        page.getByPlaceholder("Enter goal content for this conversation..."),
      ).toHaveValue("Resolve issue");
      await respond(page, { data: { ...record, revision: 4 }, error: null });
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect.poll(async () => (await calls(page)).length).toBe(1);
      expect((await calls(page))[0].args.p_payload.meetingContext).toEqual({
        goal: "Resolve issue",
        agenda: "Account access",
      });
    },
  );
  await check("desktop-only preferences are hidden", {}, async page => {
    await expect(page.getByText("Answer ready chime", {exact: true})).toHaveCount(0);
    await expect(page.getByText("Highlight key insights", {exact: true})).toHaveCount(0);
    expect(await calls(page)).toEqual([]);
  });
  await check(
    "deleted cloud version clears editor without another write",
    editor,
    async (page) => {
      await nameInput(page).fill("Local draft");
      await respond(
        page,
        { error: { code: "40001" } },
        { data: [{ ...record, deleted: true, revision: 7 }], error: null },
      );
      await page.getByRole("button", { name: "Save", exact: true }).click();
      await expect(
        page.getByText(
          "The cloud version deleted this profile, but you have unsaved edits.",
        ),
      ).toBeVisible();
      await page.getByRole("button", { name: "Use cloud version" }).click();
      await expect(
        page.getByRole("heading", { name: "This profile isn’t available" }),
      ).toBeVisible();
      expect(await calls(page)).toHaveLength(2);
    },
  );
  await check(
    "refresh transport failure retains saved profile",
    { initialRows: [record] },
    async (page) => {
      await respond(page, { throw: "Connection interrupted" });
      await page.getByRole("button", { name: "Refresh", exact: true }).click();
      await expect(
        page.getByRole("button", { name: "Failed", exact: true }),
      ).toBeVisible();
      await expect(
        page.getByRole("heading", { name: "Engineer", exact: true }),
      ).toBeVisible();
      await expect(page.getByRole("status")).toContainText(
        "Connection interrupted",
      );
    },
  );
  console.log(`${passed} profiles editor browser checks passed`);
} finally {
  await browser.close();
  server.close();
}
