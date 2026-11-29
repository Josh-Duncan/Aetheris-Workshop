# Power Apps GitHub File Reader (custom connector)

A read-only Power Apps / Power Platform **custom connector** that reads a **single file**
from any GitHub repository the backing token can access. One `GET` operation, no writes —
safe to hand to an agent as a grounding/read tool.

## What it is

A thin wrapper over one GitHub REST v3 endpoint:

```
GET https://api.github.com/repos/{owner}/{repo}/contents/{path}
```

That's the whole tool. It maps to GitHub REST v3 "Get repository content."

GitHub returns the file **base64-encoded** in the `content` field. This connector includes a
small **response-transform custom code** script that decodes it and adds a readable
**`decodedContent`** field, so callers get usable text instead of base64. See Step 5a.

## Operation

| | |
|---|---|
| **Operation ID** | `ReadGitHubFile` |
| **Method** | `GET` |
| **Request URL** | `https://api.github.com/repos/{owner}/{repo}/contents/{path}` |
| **Parameters** | `owner` (user or org), `repo` (repository name), `path` (file path) |

**File paths only.** Directory enumeration is out of scope — use a directory-listing tool
(e.g. the GitHub MCP `get_file_contents`) for that.

## Authentication

A **GitHub fine-grained Personal Access Token** (read-only *Contents + Metadata*),
presented in the `Authorization` header and stored in the connection — never in the spec.

- **Never commit the token.** It lives in the connection; the spec uses a placeholder.
- **The PAT's repository selection IS your reach boundary.** A public-only token can't read
  private repos; a repo-scoped token can't read repos outside its grant. If a read `404`s,
  widen the token's fine-grained Repository access (e.g. to "All repositories") — no
  connector change needed.
- :warning: **You must include the literal `Bearer ` prefix on the token value** (with the
  trailing space). This connector uses a plain API-key header, so Power Platform passes the
  value through **exactly as typed** — it does **not** prepend `Bearer` for you. A bare token
  returns **401 Unauthorized**.

---

## Walkthrough: build the connector

### Before you start

- A **Power Platform environment** where you can create custom connectors.
- A **GitHub fine-grained PAT** (created in Step 1).

> :warning: **The 1-custom-connector cap.** The number of custom connectors you can create
> depends on your plan. Per the Microsoft Learn
> [Custom connector FAQ](https://learn.microsoft.com/connectors/custom-connectors/faq#api-and-openapi),
> for Power Automate and Power Apps:
>
> | Plan | Custom connectors you can create |
> |------|----------------------------------|
> | Free plan | one |
> | Office 365 and Dynamics 365 plans | one |
> | Per user plan | 50 |
>
> The FAQ also notes that dynamic scaling of connectors isn't supported in a free or
> pay-as-you-go environment, so the number that can be created there is one. If that single
> slot is already occupied, add this as an operation to your existing connector instead of
> creating a new one — the per-file limit is 256 operations. Raising the cap requires a
> **Per-user (premium) or trial license**; see
> [Power Automate limits and configuration](https://learn.microsoft.com/power-automate/limits-and-config#request-limits).
>
> Also from the same FAQ: only **OpenAPI 2.0 (Swagger)** is supported for import (the spec
> in this folder is already 2.0), and the definition file must be **less than 1 MB**.

### Step 1 — Create your GitHub fine-grained PAT

Follow GitHub's official guide —
[Managing your personal access tokens → Creating a fine-grained personal access token](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-fine-grained-personal-access-token).
When you create it:

- **Repository access:** the repos you want to read (or *All repositories* for broad reach).
- **Repository permissions:** **Contents → Read-only** and **Metadata → Read-only**. Leave
  everything else at *No access*.
- Copy the token — you paste it once, at connection time. It never goes in the spec.

### Step 2 — Import the OpenAPI file

1. Sign in to [Power Apps](https://make.powerapps.com) (or [Power Automate](https://make.powerautomate.com)).
2. Left pane → **Data → Custom connectors**.
3. **New custom connector → Import an OpenAPI file**.
4. Name it **`PowerApps-GitHub-File-Reader`**, select
   `config/github-file-reader-swagger.json` from this folder, then **Continue**.
   - :warning: **No parentheses in the connector name** — it causes a silent create failure. Use hyphens.
   - :warning: The spec must be **OpenAPI 2.0 (Swagger)**. 3.0 is not supported for import.

### Step 3 — General page

- Confirm **Host** = `api.github.com`, **Base URL** = `/`, scheme **HTTPS**. These come from
  the spec — leave them.

### Step 4 — Security page (API key)

- **Authentication type:** API Key.
- **Parameter label:** `GitHub PAT` (this is what you'll see at connection time).
- **Parameter name:** `Authorization`
- **Location:** Header

> :warning: **Remember the `Bearer ` prefix.** You'll enter the key value as `Bearer <YOUR_PAT>`
> when you create the connection (Step 6). The connector does not add `Bearer` for you.

### Step 5 — Definition page (verify, don't rebuild)

The import creates the **`ReadGitHubFile`** action. Confirm:

- **Request:** `GET https://api.github.com/repos/{owner}/{repo}/contents/{path}`
- Three **path** params — `owner`, `repo`, `path` — each defined **inline** on the operation
  with **`x-ms-url-encoding: single`**.
- If an **`Accept`** header param is present (internal visibility + a default value), it
  **must be marked Required** — otherwise import throws: *"Select Required for this parameter
  since it has internal visibility and has a default value specified."* (You can alternatively
  delete it; GitHub returns JSON without it.)

Then **Create connector**.

### Step 5a — Add the custom code (decode file content)

GitHub returns the file **base64-encoded** in `content`. Without this step the connector
returns base64 and callers must decode it themselves. The included script decodes it into a
readable **`decodedContent`** field.

1. Go to the connector's **Code** tab.
2. Paste the contents of `config/transform-decode-content.csx` (or **Upload** it — only `.cs`
   or `.csx` files are accepted).
3. Toggle **Code Enabled**.
4. Under **Select actions and triggers**, choose **`ReadGitHubFile`** (or leave blank to
   apply to all operations).
5. **Update connector.**

Requirements (per Microsoft Learn —
[Write code in custom connectors](https://learn.microsoft.com/connectors/custom-connectors/write-code)):
the class **must** be named `Script` and implement `ScriptBase`; target is **.NET Standard
2.0** with a limited set of supported namespaces; **max 5-second execution, 1 MB file**. The
editor only does syntax highlighting — test locally if you modify it.

> :warning: When code is enabled it **takes precedence** over the codeless definition for the
> selected operations. This script forwards the request to GitHub unchanged
> (`Context.SendAsync`) and only transforms the response, so the `GET` still reaches
> `api.github.com`.

### Step 6 — Create a connection

1. **New connection** → in the **GitHub PAT** field, enter the FULL header value **including
   the `Bearer ` prefix**:
   ```
   Bearer ghp_your_fine_grained_token_here
   ```
   :warning: Include `Bearer ` and the space. A bare token (no `Bearer`) returns **401 Unauthorized**.
2. **Create**, then :hourglass_flowing_sand: wait a minute or two before testing — a fresh
   API-key connector isn't immediately ready.

### Step 7 — Test

1. **Test** page → select your connection.
2. Enter a known public file, e.g. `owner = octocat`, `repo = Hello-World`, `path = README`.
3. **Test operation** → expect **HTTP 200** with the file's JSON. With the custom code
   enabled you'll also see a **`decodedContent`** field containing the readable file text.

### Troubleshooting

**If it 401s** — you almost certainly entered the token **without the `Bearer ` prefix**. The
connection value must be `Bearer <token>`, not just `<token>`. Edit the connection and
re-enter it with the prefix.

**If it 404s** — read this before blaming the token (it's the trap that cost hours):

1. **basePath doubling.** If you add this operation to a connector whose `basePath` hard-codes
   a single repo (e.g. `/repos/OWNER/REPO`), Power Platform prepends that to the new op and the
   path **doubles** → `.../repos/OWNER/REPO/repos/{owner}/{repo}/contents/{path}` → `404` with a
   bare `{"message":"Not Found"}`. **Fix:** flatten `basePath` to `/` and absorb any prefix into
   each legacy operation's path, keeping every resolved URL identical.
2. **Stale cache.** The connector replays cached 404s (`x-ms-apihub-cached-response: true`).
   Use a **fresh** repo/path you haven't tried to dodge the cache while diagnosing.
3. Only if a *genuinely new, correctly-formed* request 404s is it a **token reach** issue →
   widen the PAT's fine-grained Repository access (no connector change needed).

**If `decodedContent` is missing or empty** — confirm the code is **enabled** and bound to
`ReadGitHubFile` (Step 5a). An empty `decodedContent` on a binary/non-text file is expected
(the script catches decode failures and returns an empty string rather than erroring).

### Step 8 (optional) — Use it in Copilot Studio

Add the connector as a tool/action to your agent and bind `owner` / `repo` / `path`.

---

## Boundaries

- **Read-only by design.** No write/create/delete. A writer would be a separate tool.
- GitHub's "Get content" returns files **up to a size limit**; large files need the
  blobs / Git Data API or a raw download.
- **Rate limits apply** (authenticated is higher than anonymous). Handle `403` / rate-limit
  with backoff.
- The custom code runs under a **5-second / 1 MB** limit and decodes text; very large files
  may not decode within that budget.

## Files

- `config/github-file-reader-swagger.json` — the importable, sanitized Swagger 2.0 spec
  (`{owner}/{repo}/{path}` parameterized, PAT as a placeholder).
- `config/transform-decode-content.csx` — the response-transform custom code that decodes the
  base64 `content` into a readable `decodedContent` field (Step 5a).

## License

See the repository `LICENSE`. No secrets or private infrastructure details are included —
supply your own PAT and target repos.
