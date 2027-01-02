---
name: google-ultra
description: Use the owner's Google AI Ultra plan from any agent - generate or edit images on plan quota, understand video and audio files, run Google-grounded web research, run Python on Colab GPUs and TPUs, and reach Gemini Notebook (formerly NotebookLM) - through official Google surfaces only. Use when a task needs a generated or edited image, a video or audio file watched or transcribed, a GPU or TPU this Mac lacks, a second grounded web search, or a source notebook; also before wiring any Google AI tool, wrapper, or API key into an agent.
---

# google-ultra

Ultra is several separate allowances, not one pool.
Pick the surface whose allowance fits the task, and read its meter before a long run.

| Need | Surface | Allowance | Meter |
|---|---|---|---|
| Coding, reasoning, video, audio, images, grounded search | `agy` (Antigravity CLI) | `gemini` lane, five-hour and weekly windows | `quota-axi` or `agy usage` |
| Claude Opus 5.5 without spending Claude Max | `agy --model claude-opus-5-5-high` | `claude_gpt` lane, separate windows | `quota-axi` |
| GPU or TPU for Python | `colab` (Colab CLI) | monthly Colab compute units | `colab --auth=adc usage` |
| A large source collection to keep and query | Gemini Notebook | per-notebook source limits | notebook.google.com |
| Gemini API calls from code | paid API key | monthly Google Cloud credits, once redeemed | aistudio.google.com/billing |

Model choice and tier routing stay in the global operating manual; this skill covers only the capabilities it does not.

## 1. Headless `agy`

```sh
agy -p "<prompt>" --model gemini-helium-high --output-format json --print-timeout 110s
```

- Read `.status` and `.response` from the JSON, and use `--json-schema '<schema>'` when a script needs a field: the value arrives in `.structured_output`.
- Add `--add-dir <dir>` for files outside the working directory.
- `status: SUCCESS` and exit code 0 mean the turn ended, not that the work happened: a failed shell command still reports both.
  Check the effect itself (the file exists, the test passes).
- When the prompt needs shell commands, start it as `PATH="/bin:$PATH" agy ...`.
  `agy` takes `zsh` from `PATH`, and its macOS sandbox cannot execute the Nix-profile one, so each sandboxed command fails with exit code 71 and `sandbox-exec: execvp() ... Operation not permitted`.
  The system shell fixes that with the sandbox still on; do not reach for `--dangerously-skip-permissions` instead.
- Helium is enough for the tool-driven jobs below, because the tool does the work.
  Each run costs about 40,000 input tokens of agent overhead, so batch related asks into one prompt.

### Images

```sh
agy -p "Generate one image with your image generation tool: <brief>. Aspect ratio 16:9. Return the absolute path of the file it wrote." \
  --model gemini-helium-high --output-format json --print-timeout 110s \
  --json-schema '{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}' > out.json
src=$(jq -r '.structured_output.path // empty' out.json)
[ -s "$src" ] && cp "$src" <destination>.jpg || { echo "no image produced" >&2; exit 1; }
```

- The file is written under `~/.gemini/antigravity-cli/brain/`, so always copy it out, and always look at it before using it.
- Output is a JPEG of about one megapixel (1024x1024, or 1344x756 at 16:9), with no transparency.
  Convert or upscale locally when the target needs PNG or more pixels.
- To edit, name the input's absolute path in the prompt, pass its directory with `--add-dir`, and say what must stay unchanged.
- Charts, diagrams, and anything with exact text or numbers belong to `dataviz`, `archify`, or `diagram-design`, never to an image model.
- Never make a realistic image of a real person, and never present a generated image as a photograph or as evidence.

### Video and audio

Ask it to read the file with its file reading tool, and pass the directory with `--add-dir`.
It reports speech and visuals with timestamps.
Check a claim that matters against a frame: `ffmpeg -ss <time> -i <file> -frames:v 1 frame.png`.

### Grounded search

Ask for the answer with source URLs.
Open the cited page before relying on it: a cited URL is a pointer, not proof.

## 2. Colab GPUs and TPUs

Run `colab --auth=adc skill` for the full operator guide that matches the installed version; these are the rules that matter here.
Every `colab` call needs `--auth=adc` before the subcommand, including the guide's own examples: the default is a browser login, which blocks an agent and can leave a VM running.

```sh
colab --auth=adc usage                                 # balance before, and after

# One self-contained script whose printed output is the result: provision, run, tear down
colab --auth=adc run --gpu T4 --timeout 1800 -- train.py --epochs 3

# A job that reads other local files or writes files you need
colab --auth=adc new -s job --gpu T4
colab --auth=adc upload -s job data.csv /content/data.csv
colab --auth=adc exec -s job -f train.py --timeout 1800
colab --auth=adc download -s job /content/model.pt model.pt
colab --auth=adc stop -s job
```

- `run` sends only the one script file, and releases the VM with every file on it when the script ends, even when it fails, but not when the local `colab` process is killed.
- After `new`, always finish with `colab --auth=adc stop -s <name>`, even when a step fails, because an idle VM burns units.
- Start `run` and long `exec` calls with a command limit longer than the job, in the background if needed.
  If one is killed, find its VM with `colab --auth=adc sessions` and stop it with `colab --auth=adc stop -s <name>`, using the endpoint when the name shows as `?`.
- `--timeout` is the longest silence allowed, and its default of 30 seconds aborts a quiet download or epoch.
- In `run`, put colab's own options first, then `--`, then the script path and its arguments.
  Without `--`, colab takes any option it knows (`--timeout`, `--gpu`, `--tpu`, `--keep`, `--high-mem`, `-s`) even after the path, whatever its `--help` says: a script's own `--keep` never reaches it and leaves the VM running.
  `--env` is the exception: colab takes it even after `--`, as `KEY=VALUE` for the script's environment, so rename a script's own `--env` option or have the script read an environment variable.
- `exec` passes no arguments to the script; use `--env KEY=VALUE` instead.
- `--gpu` accepts only `T4`, `L4`, `G4`, `A100`, or `H100`, and rejects anything else.
- Start with T4 or L4, and ask the user before an A100, an H100, a TPU, or any run expected to last over an hour.
- Everything you run or upload goes to a Google VM, so ask before sending private data or proprietary strategy code.
- A 401 or 403 from `usage` or `sessions`, or while `new` or `run` creates a session, means missing login scopes; section 4 has the command.
  `appears to be lost (404/401)` means the VM is gone, not a login problem: confirm with `colab --auth=adc sessions`, then start again.

## 3. Gemini Notebook

Google serves an official MCP endpoint, `https://notebook.googleapis.com/mcp`, in public preview for personal accounts.
It can create, list, read, and update notebooks and add sources (web pages, YouTube, text, files).
It can also ask a notebook a question (`ask_notebook`) and returns an answer grounded in the sources, with citations.
It cannot make audio or video overviews; those stay in the web app.
Use it to load a corpus once and question it from any later session.
It is not registered by `ic-mcp`, because it needs the owner's Google Cloud project and login first.
Until then, have `gemini-4-carbon-high` read the files through `agy` for an answer inside this session.

## 4. One-time login, by the user only

Agents never run these: each opens a browser for the owner's consent.

```sh
gcloud auth login
gcloud auth application-default login --scopes=openid,https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/colaboratory,https://www.googleapis.com/auth/notebook
```

A later application-default login replaces these scopes, so always pass the whole list.
The stored credential can act on every Google Cloud project the account owns; never print it or its access token.

## 5. Do not use

- **Jules**: Google shut it down on 2026-12-31 and points to Antigravity.
- **`gemini` (Gemini CLI) as an Ultra surface**: it stopped serving personal Ultra logins on 2026-06-18, so it runs only on an API key and never on the plan.
- **Third-party Flow, NotebookLM, or Antigravity wrappers and proxies**: they drive a logged-in browser or reuse a login token.
  Google's terms allow suspending access for that, and Flow has no official API, so video generation stays in the Flow web app.
- **The Ultra quota for other apps** (OpenCode, Pi, and a few listed others): a pilot that ends 2027-01-09.
  Its prompts may be used to improve Google's models, so never use it on private or proprietary code.
