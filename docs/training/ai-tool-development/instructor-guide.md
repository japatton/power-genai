# AI Tool Development Fundamentals — Instructor Guide

**60 minutes, instructor-led. This document is never projected.**

You are reading this; the room is reading the certstudy platform. Everything below is written to be
picked up cold twenty minutes before class. Read the pre-flight, skim the segment map, then work
segment by segment. The demo cues are exact — every command in this guide has been confirmed against
the PowerGenAI repository, and nothing is described that the code does not do.

---

## 1. What this class is, in one paragraph

The class teaches five fundamentals of building AI-backed tools. PowerGenAI is the worked example —
a 636-commit PowerShell assistant that happens to demonstrate every one of them in shipping code.
The fundamentals are the spine and they are language-neutral; attendees will go build in Python or
Go or TypeScript and the lessons must survive that. PowerShell specifics are always introduced,
never assumed. The class is deliberately funny, and every joke carries the point it jokes about. If
a bit ever costs you a teaching beat, the bit was wrong.

**Two things about the pitch change how you deliver it.** First, the room is **mixed-technical** —
some of them write code every day and some of them approve budgets, and every lesson is built to
work for both. So every lesson opens on something concrete *before* it names its principle, and you
should open the same way. **Never begin a segment by defining a term.** The definition lands in
thirty seconds once the room has felt the problem; led with, it lands on nobody. The five openings
are `Point it at a log`, `Same command, two backends`, `It has never heard of DEPOT-SQL-02`, `It says
restart the service`, and `Five out of five, or three?` — concrete every time.

Second, one command runs through all five segments as a single worked example: **`/summarize-log`**.
It is on screen in every lesson and it is your spoken spine. See §5.

The follow-on hour is hands-on and has its own student playbook. That hour is not your problem
today, but see §11 for the one thing you must not conflate when answering questions about it.

---

## 2. The setup — what is where

| Thing | Where it lives | Notes |
| --- | --- | --- |
| You | Remoted into the homelab | Everything below happens on that remote desktop, not your laptop |
| The slides | certstudy platform, track `ai-tool-development`, module `01-fundamentals` | Five lessons, one per segment |
| The terminal | The platform's embedded **lab** shell (`first-skill` lab, `layout: wide`) | Full-width terminal, instructions above it |
| PowerGenAI | Baked into the lab image at `/home/learner/.local/share/powershell/Modules/PowerGenAI/` | Six-item layout; folder **must** be named `PowerGenAI` |
| The model | The **`claude`** provider — the Claude Code CLI, already installed and logged in | **No gateway key is involved.** Nothing to set, nothing to leak |
| The fallback model | **Ollama** at `http://192.168.1.234:11434` — `qwen3:14b` or `llama3.1:8b` | Set `POWERGENAI_OLLAMA_URL` before launch or `/provider ollama` will look at localhost and fail |

You never touch `GENAI_API_KEY` in this class. The `claude` provider is a `cli` provider — PowerGenAI
shells out to the logged-in Claude Code CLI in pure-chat mode with every tool disabled. That means
two things you should know before you're asked: replies are **buffered, not streamed** (no
token-by-token effect — do not promise one), and the first call of the session pays CLI startup, a
few seconds. Warm it in pre-flight so the cold open doesn't.

---

## 3. The single most important sentence in this guide

**If a demo is slow, stalls, or wobbles, switching `/provider` on stage is not a recovery. It is
segment 2's proof that the choke point works. Say that out loud when you do it.**

Not as a joke, not as an apology — as the point. The line is roughly:

> "That's slower than I'd like. Watch — I'm going to move this entire application onto a different
> model, on a different machine, over a different protocol, mid-sentence. One command. That's the
> lesson for segment two, and I didn't plan to teach it here."

Then type it, then carry on. Every Plan B in this guide is built on that sentence rather than on an
apology, and the whole class is more convincing when a demo goes sideways than when it doesn't.
An audience that watches you route around a failure in one command has understood the choke point
better than any diagram will teach them.

The corollary: **never say "sorry, it's being slow."** You are not apologising for a design that is
working exactly as designed.

---

## 4. Pre-flight

### The night before (T-24h) — about 20 minutes

Do these once, properly. They are the ones that bite you five minutes before class if you skip them.

1. **Launch by hand and confirm the TUI paints.** Before anything else. Type `pwsh`, then
   `Import-Module PowerGenAI`, then `Start-GenAIChat` — as three separate typed commands, never as
   `pwsh -c`, which demonstrably refuses the interactive UI. If it paints, you are on Mode A and the
   rest of this list is routine. If it doesn't, you are on Mode B (§4.4) and you want to know that
   tonight, not at 09:01. Then set the model so the header is honest (see "Make the header tell the
   truth about the model", below).
2. **Full dry run of the cold open.** Run the `/buildfeature` in §6.1 end to end and answer `N` at
   the save prompt, exactly as you will on stage. This is the single highest-value thing on this
   list — it warms the CLI, it tells you how long generation actually takes on this box tonight,
   and it leaves you the artifact that becomes your Plan B.
3. **Separately, confirm the module can write.** `/buildfeature` saves into the module's own
   `Public/` folder and appends to `Logs/buildfeature-audit.jsonl` under the module base. If either
   is read-only in the container you find out at the worst possible moment — the save prompt. Run a
   second, throwaway `/buildfeature`, answer `y`, confirm the file appears in `Public/`, then delete
   it. Do not leave it registered.
4. **Keep the audit line.** After the dry run, the last line of
   `Logs/buildfeature-audit.jsonl` is a complete record of that run — including the full generated
   code in its `generated` field and your `decision`. That line is Plan B for segment 1 *and* the
   live artifact for segment 4. Note the path.
5. **Capture the screenshots.** Take browser screenshots of: the `/buildfeature` numbered preview,
   the save prompt, a chat turn showing the dim `Recalled:` line, and the `/gauntlet list` output.
   Put them in one browser tab, in segment order. This is Plan C for everything.
6. **Seed the memory session.** Segment 3 needs facts to recall. Create the session and put three
   facts in it (§4.3). Then prove recall actually fires by typing a message containing one of the
   trigger words and watching for the `Recalled:` line.
7. **Prove the Ollama fallback.** Switch to it, list models, run one prompt, switch back. If it
   doesn't work tonight it will not work tomorrow, and it is your recovery path for the whole hour.
8. **Optional — stage a log file for the running example.** Segment 2's mid-segment prompt reads
   better as a live `/summarize-log` than as a generic question (§6.2), because then the demo *is*
   the slide. If you want that, drop any real log into the container's home directory tonight and
   write the path down. `/summarize-log` needs a file that exists — pointed at nothing it returns a
   usage message, which is a poor thing to put on a projector. Anything with errors in it works; the
   point is one command hitting two backends, not the log's contents. Skip this and the thread is
   still fully deliverable verbally, which is how it is written.

### Twenty minutes before (T-20)

| # | Check | How you know it passed |
| --- | --- | --- |
| 1 | Remote session to the homelab is up and stable | You can type in it without lag |
| 2 | certstudy platform loads; the `ai-tool-development` track opens | Five lessons listed under `01-fundamentals` |
| 3 | Browser zoom set for the projector | Bump to 125–150%; **walk to the back of the room and read the smallest fence label** |
| 4 | The lab page is open and is the **wide** layout | Terminal is full-width with instructions above it, not side-by-side |
| 5 | Terminal is at least ~90 columns after zoom | `/memory list` prints six aligned columns without wrapping |
| 6 | `pwsh -v` reports **7.6+** | The manifest fails fast under anything older — this is not a warning, it's a refusal |
| 7 | `Import-Module PowerGenAI` succeeds silently | No output is success |
| 8 | **`Start-GenAIChat` reaches the TUI, launched by hand** | Header, input box, mascot. **Highest-risk item on this list** — `pwsh -c` demonstrably refuses the UI. See the launch sequence below |
| 9 | The **mascot renders**, or you kill it | Garbage characters at launch → set `POWERGENAI_NOSIXEL=1` and relaunch. Browser terminals frequently do not do sixel |
| 10 | `/doctor` — read every line | Provider, model, slash-command count, skills count, sessions, terminal caps. One screen, entirely offline |
| 11 | `/provider` shows `claude` active | The `*` is on the `claude` row |
| 12 | The CLI is warm | One short prompt, any prompt. The first call pays startup; spend it now |
| 13 | Demo session is active with its seeded memories | `/memory list` shows your three facts |
| 14 | Ollama URL is set **before** launch | `POWERGENAI_OLLAMA_URL=http://192.168.1.234:11434`. Without it `/provider ollama` looks at localhost. **Confirmed reachable from the container** |
| 15 | The header names a **claude** model | Otherwise it shows the gateway default and the room will ask. See "Make the header tell the truth" below |
| 16 | `/buildfeature` smoke-tested **under `claude`** | The README claims it needs an HTTP provider; the code disagrees. Prove it here, not at minute two |
| 17 | The module's `Public/` and `Logs/` are writable by `learner` | A known image bug had `Public/` root-owned so a save would fail. Being fixed in the image — **verify anyway** |
| 18 | Screenshot tab is open, in segment order | Second browser tab, one scroll away |
| 19 | Notifications silenced, other tabs closed | Nothing pops up mid-generation |

### The launch sequence — type it by hand, never with `pwsh -c`

**This is the single highest-risk item in the whole pre-flight. Do it first, and do it by hand.**

Verified in the actual lab container: launching with `pwsh -NoProfile -c "Import-Module PowerGenAI;
Start-GenAIChat"` makes PowerGenAI **refuse the interactive UI** — *"PowerGenAI's interactive UI needs
a real console with VT support."* It refuses cleanly rather than printing garbage, which is correct
defensive behaviour, but it means **a one-liner launch does not give you a TUI.** Setting
`TERM=xterm-256color` does not change it. The refusal is an artifact of the non-console `-c` host,
not of the terminal itself — a human typing `pwsh` and then the commands is a different code path.

So: start an interactive shell first, then import, then launch. Four separate lines, typed:

```
$env:POWERGENAI_OLLAMA_URL = 'http://192.168.1.234:11434'
pwsh
```

Then, at the `PS>` prompt inside that shell:

```
Import-Module PowerGenAI
Start-GenAIChat
```

**Confirm the TUI actually paints** — header, input box, mascot. That check takes about a minute and
it is the difference between a smooth hour and improvising at minute two. If it does not paint,
`POWERGENAI_FORCE_TUI` is the first lever:

```
$env:POWERGENAI_FORCE_TUI = 1
```

If it still refuses, you have not lost the class — see §4.4, which gives you a fully verified way to
run every offline demo with no TUI at all.

Also useful: `$env:POWERGENAI_NOSIXEL = 1` if the mascot prints garbage (the container renders it
fine, so you probably won't need this), and `$env:POWERGENAI_NO_PICKER = 1` once your demo session
is the most recent one — it skips the launch picker and resumes straight into it, which is what you
want for a cold open.

**Ollama is confirmed reachable from the lab container** at `http://192.168.1.234:11434`, so the
segment 2 switch and every "just change providers" fallback in this guide genuinely work. Set the URL
before you launch, because it is read when the provider resolves.

### Make the header tell the truth about the model

Under the `claude` provider the header still shows the **gateway's** default model id — you will see
something like `Model: gemini-3.1-pro-preview` while the Claude CLI is actually running `sonnet`.
This is confirmed, and it shows up in headless JSON output too, not just the TUI header. It is not a
bug in the provider — the CLI call resolves its own model and skips the non-claude id — but on a
projector it reads as a mistake and will earn you a question mid-demo.

Fix it before class, either with an environment variable before launch:

```
$env:POWERGENAI_CLAUDE_MODEL = 'sonnet'
```

or from inside the TUI, once, before anyone is watching:

```
/model sonnet
```

Either way the header then matches what is actually answering. Say `sonnet`, `opus`, `haiku`, or an
explicit `claude-*` id — anything else is treated as non-claude and skipped.

Leave `POWERGENAI_PROFILE` **unset**. Unset means `il5`, which is the shipped posture, and `/doctor`
will print `[OK] Profile: il5 (shipped posture; accreditation controls in force)`. That line is worth
more in segment 4 than any convenience the `open` profile would buy you. The `open` profile is the
students' concern in the hands-on hour, not yours today.

### 4.3 Seeding memory for segment 3

Segment 3 is dead without something to recall. Create a session bound to a scratch directory and put
three facts in it — one obviously personal, one obviously project-shaped, one you can ask a question
about that the model could not possibly guess.

```
/session new class-demo
/remember --type user I present from a homelab and demo through the certstudy lab shell
/remember Class lab gateway listens on port 8443 with TLS terminated at Caddy
/remember --type reference PowerGenAI ships to IL5 with POWERGENAI_ENABLE_VERIFY unset
```

Each one prints `• Remembered '<name>' (<type>, <scope> scope).` followed by the file path and a hint
about the `triggers:` line. **Write the three names down** — a fact's name is derived from its first
six words, lowercased and joined with hyphens, and you will need the exact spelling for `/memory show`
on stage. The second fact above should come out as `class-lab-gateway-listens-on-port`; read it from
the output rather than trusting that.

Note that same fact contains a number no model could invent, which is what makes the segment-3
before/after honest rather than merely suggestive.

**Optional fourth fact, and it makes segment 3 line up exactly with the slide.** The lesson's example
is a scanner baseline the model was never told; seed one and your live recall mirrors the deck
instead of merely rhyming with it:

```
/remember DEPOT-SQL-02 vulnerability scanner produces about 60 failed binds per hour, which is normal
```

Read the derived name out of the printed output rather than guessing it, then the question you ask on
stage can be the one from the slide — *is DEPOT-SQL-02 in trouble again* — and the `Recalled:` line
names the fact that stopped the model getting it wrong.

Then verify recall actually fires — type a message containing one of the trigger words and confirm
the dim `Recalled: <name>` line appears above the reply.

> **Know this failure mode.** The `Recalled:` line only prints inside the TUI. If PowerGenAI fell
> back to a non-TUI mode, recall still happens and the answer still changes — but the visible proof
> is gone, and that proof is the demo. If you don't see it in pre-flight, set `POWERGENAI_FORCE_TUI=1`
> and relaunch. If it still doesn't appear, you have no live segment-3 visual: use the screenshot
> and drive the point from `/memory show` and `/context`, which are both offline and both excellent.

**A scoping gotcha worth thirty seconds of your attention.** `/remember` with no `--type` defaults to
`project`, which means **workspace** scope — and the workspace is keyed to the working directory you
were in when you wrote the fact. Seed the facts *after* `/session new class-demo`, and demo from that
same session, or segment 3 opens on `• No memories yet.` The order in the block above is already
correct; just don't rearrange it. If you want belt and braces, add `--global` to one of the three so
at least one fact follows you regardless.

### 4.4 Two ways to drive the demos — pick one before class

You do not have to bet the hour on the TUI. There are two ways to put PowerGenAI on a projector, and
the second one is **verified to work with no TUI, no session, and no network at all**.

**Mode A — the TUI.** What you get from `Start-GenAIChat`, typed by hand. Slash commands, the header,
the mascot, the `Recalled:` line. This is what the product actually looks like day to day and it is
the honest thing to show the room. Use it if pre-flight proves it paints.

**Mode B — direct cmdlet calls in a plain `pwsh`.** Every file in `Public/` is an exported function,
so the commands are also ordinary cmdlets. This was tested end to end: import the module in a bare
shell and the offline demos all run, print identical output, and need no REPL. The mapping:

| Slash command | Cmdlet equivalent |
| --- | --- |
| `/doctor` | `Get-GenAIDoctor` |
| `/provider` | `Set-GenAIProvider -CommandInput ''` |
| `/provider ollama` | `Set-GenAIProvider -CommandInput 'ollama'` |
| `/memory list` | `Set-GenAIMemory -CommandInput 'list'` |
| `/memory show <name>` | `Set-GenAIMemory -CommandInput 'show <name>'` |
| `/remember <fact>` | `New-GenAIMemory -CommandInput '<fact>'` |
| `/context` | `Set-GenAIContext -CommandInput ''` |
| `/skills` | `Show-GenAISkill -CommandInput ''` |
| `/gauntlet list` | `Set-GenAIGauntlet -CommandInput 'list'` |
| `/buildfeature <desc>` | `New-GenAIFeature -Description '<desc>'` |

All ten of those were confirmed working from a one-line `pwsh -NoProfile -c` with the module imported
by path — including the full `/gauntlet list` pack listing with its refusal line, `/memory` write,
list and show, and `/doctor`. **That is Mode B's whole value: the TUI question stops mattering for
seven of your ten demos.** The commands that genuinely need a live session — `/apply`, `/task run` —
are not on this list and are not on your critical path anyway.

**Mode C — headless one-shots** (`Start-GenAIChat -Prompt '...'`) for the *chat turns* specifically:
segment 2's "ask the other model a question" and segment 3's before/after. Output is clean, has no
TUI chrome, and reads well from the back of a room.

> **But know Mode C's failure mode before you rely on it.** On a failed turn, `-OutputFormat text`
> — the default — emits **absolutely nothing**. No error, no message, a blank line. Confirmed: a
> failed headless turn returns empty in text mode, and only `-OutputFormat json` reports it, as
> `"ok": false` with a null reply. On stage, silence is indistinguishable from "the model returned
> nothing", and you will stand there wondering whether to wait. If you use Mode C for a demo you
> cannot afford to lose, run it as `-OutputFormat json` so a failure announces itself, or accept
> that empty output means failure and go straight to Plan B.
>
> That same JSON also reports the gateway's model id rather than the claude one — another reason to
> set `POWERGENAI_CLAUDE_MODEL` in pre-flight.

**Recommendation.** Prove the TUI in pre-flight and run Mode A, showing the real product. Keep Mode B
in your pocket as the recovery: if the TUI refuses, you can run seven of ten demos unchanged from a
bare shell and nobody in the room will know anything went wrong. Mode C is a stylistic upgrade for
the two chat turns, not a default — its silent failure makes it the worst of the three to be
surprised by.

---

## 5. Segment map

**This table is the contract. The certstudy track, the student playbook, and this guide state the
same five segments and the same five timings.** If a timing needs to change, it changes in the
implementation plan first.

| # | Clock | Lesson on screen | Runs | Fundamental | 2001 hook |
| --- | --- | --- | --- | --- | --- |
| 1 | 0:00 – 12:00 | `01-the-dawn-of-tools.md` | 12 min | A chatbot returns prose to a person; a **tool** returns structured output another program consumes | Bone-to-spaceship match cut. **Plant** the 4th wall, don't pay it off |
| 2 | 12:00 – 22:00 | `02-the-monolith-has-one-door.md` | 10 min | **One provider choke point.** Every AI call routes through it | The monolith doesn't care who touches it |
| 3 | 22:00 – 35:00 | `03-my-mind-is-going.md` | 13 min | **Context is the product.** The craft segment — give it the room | HAL's deactivation as context loss |
| 4 | 35:00 – 46:00 | `04-im-afraid-i-cant-do-that.md` | 11 min | **Structured output + the trust boundary, folded** | **The AE-35 unit** — confidently wrong. Then the line, inverted |
| 5 | 46:00 – 60:00 | `05-circle-of-life.md` | 14 min | **Evals, then the recursion** | Full 4th-wall payoff. Daisy Bell, then close on Monday |

Each lesson runs 6–8 steps. Rather than quoting step numbers that may shift, the scripts below anchor
to the **fences** — the visuals are the slides, and you always know which one you're standing on.

### The running example — `/summarize-log`, all five segments

One real command carries the whole hour. `/summarize-log <path>` ships in the product
(`Public/Get-GenAILogSummary.ps1`): it reads the last ~400 lines of a log file, redacts secrets, caps
the body while keeping the recent tail, and hands the model an instruction ending *"Be concise and
prioritize actionable findings."* It is registered as a **Prompt** — the honest label for something
that streams a paragraph at a person.

Every lesson opens on it. **Carrying this thread verbally is the single highest-value thing you can
do with this guide**, because it is what makes an abstract hour concrete: the room meets one problem
in minute one and watches it get solved five different ways.

| Seg | What `/summarize-log` is doing on screen | The sentence underneath it |
| --- | --- | --- |
| 1 | Point it at a gateway log. A fluent paragraph comes back: auth failures against DEPOT-SQL-02 from 14:02 | The nightly report wants a failure count and a list of hosts. A paragraph has neither. A chatbot ends at a person; a tool hands back findings a script can act on |
| 2 | The identical command against the DoD gateway, then against a laptop running Ollama | The command file did not change. Nothing above the door changes |
| 3 | It reports 41 failed binds for `svc_backup` as a likely credential problem | The scanner hits that host hourly and produces about 60. **41 is a quiet afternoon.** It has never heard of DEPOT-SQL-02 — everything it knows, you put there |
| 4 | The summary ends: *restart the auth service on DEPOT-SQL-02* | That is a production database host. Model quality was never the variable — the question is who decides |
| 5 | You edit *"prioritize actionable findings"* to something you like better. It reads better | Is it better, or did you get a good roll? Same prompt: 5/5, then 3/5 |

**One integrity rule.** `/summarize-log` is real; DEPOT-SQL-02 is not. The hostname, the 14:02
timestamp and the 60-binds-an-hour baseline are the deck's worked scenario, chosen because every ops
person in the room has one — they are not a log from this repository. Do not imply otherwise, and say
so plainly if asked. See §13. The thread is **verbal by design**; §6.2 is the one place a live
`/summarize-log` fits if you want it.

---

## 6. The segments

### 6.1 — Segment 1: The Dawn of Tools (0:00 – 12:00)

**On screen:** `01-the-dawn-of-tools.md`, opened before anyone sits down. You will spend the first
minute of the segment on the terminal, not the lesson, so have the lab tab ready to switch to.

**Open cold. Do not introduce yourself first.** Switch to the lab terminal and start the demo before
you have said anything about what the class is. The room should watch a model write a working
command before they know what they are watching.

```
/buildfeature a command that reports the five largest files under a path
```

**It will prompt you for a function name before it calls anything.** This trips presenters:

```
Enter a function name (e.g., Invoke-ServerPing)
```

Type `Get-LargestFile` and press Enter. Then it prints, in order:

```
• Designing feature [Get-LargestFile]...
• JSON mode: unavailable, using the fence contract
• Generating with the model (this can take a few seconds)...
```

That `JSON mode: unavailable` line is correct and expected under the `claude` provider — the CLI has
no `response_format`, so the pipeline uses its fence contract instead. Say so if anyone asks; do not
treat it as an error. (Segment 4 gets value from it: the pipeline has two ways to get structure and
picks the one the backend supports.)

**Talk over the generation.** This is the technique that makes the cold open work. Thirty to ninety
seconds of spinner is not dead air, it is your introduction — who you are, what the next hour is,
and the fact that they are watching a program write a program. Watch the terminal out of the corner
of your eye and land your last sentence as the preview appears.

You may also see one or both of these before the preview, and neither is a failure — they are the
pipeline doing its job. Say so if the room notices:

```
• Validation found 2 issue(s). Asking the model to revise...
• Critique found 1 concern(s). Asking for one revision...
```

Then the payoff — `• Validation passed. Review the generated feature:`, a rule, the generated code
as **numbered lines**, another rule, and:

```
• Command : /<whatever the model named it>
• File    : /home/learner/.local/share/powershell/Modules/PowerGenAI/Public/Get-LargestFile.ps1
Save and register this feature? (y/N)
```

The file path is derived from the function name you typed, so it is predictable. The **command**
name is chosen by the model, so don't promise the room a specific one in advance.

**Answer `N`.** Then say why, in one sentence, and refuse to explain further:

> "No. That prompt is the whole of segment four and I'm not spoiling it — but notice that a program
> wrote a program and then *asked*."

That refusal is doing three jobs: it plants segment 4, it keeps the module clean, and it produces
the audit record you will read back to the room at 35 minutes. Do not skip it for the satisfaction
of saving the file.

**Now switch to the lesson and teach the segment.** The beats:

**The lesson opens on the running example, not on a definition — start there.** The first thing on
screen is `/summarize-log C:\Logs\gateway.log` and the paragraph it returns: repeated authentication
failures against DEPOT-SQL-02 starting at 14:02, worth checking the service account. Read it out,
call it what it is — *a perfectly good paragraph* — and then say what is wrong with it:

> "Now the nightly report wants a failure count and a list of affected hosts. A paragraph has
> neither. That gap is the whole hour."

Do not open by defining "chatbot" and "tool". Let the room feel the gap first; in a mixed-technical
room the gap is obvious to everybody and the vocabulary is obvious to nobody. Say out loud that
`/summarize-log` is a real command in this product and that you will be back at it in every segment —
then actually go back to it, four more times (§5).

The `compare` fence is the load-bearing one. A chatbot's output is *prose aimed at a person*; a
tool's output is *structure aimed at another program*. That is the entire distinction, and everything
downstream — validation, gates, evals — is only possible because the second thing is inspectable.
PowerGenAI encodes the distinction in its type system: every command registers as either an
**Action** (runs locally, returns to the program) or a **Prompt** (composes a message for the model).
Forty-eight files in `Public/`, all but one self-registering its command with a declared type on the
same line as its name — fifty registrations in total, and `/doctor` reports **55 registered slash
commands** at runtime once the four built-in skills and the built-in `/clear` are counted in. That is
not a naming convention; it is the chatbot/tool boundary made machine-readable, at the moment of
registration, for every command in the product. (If you show `/doctor` on screen, 55 is the number
the room will see. Use it.)

The `decision` fence is where that becomes a rule you can apply, and the running example is its
worked case: **`/summarize-log` is registered as a `Prompt`** — the honest label for something whose
finished answer is prose a person reads. The product did not dress it up as more than it is, and
saying so is worth a beat: the gap you opened the segment with is a gap the code itself admits to.
Segment 5 comes back to that same command's instruction string and asks a harder question about it.

Then the `flow` fence — the anatomy of a tool — and the `reveal` — what structured output actually
buys you. Point back at the cold open when you hit the reveal: the reason that generated code could
be parsed, resolved against real commands, critiqued, and previewed to you as numbered lines is that
it arrived as *structure*, not as a paragraph about a command.

**The 2001 hook.** The bone-to-spaceship match cut. One line, over the `flow` fence, and then move.
The first tool was a bone; this one writes its own successors. Don't explain the cut — if they know
it, they know it, and if they don't, the sentence still works.

**Plant the fourth wall and walk away from it.** Somewhere in the last two minutes, as an aside,
flat, without a smile: *"This slide was written by an AI, by the way. Hold that thought."* Then move
on immediately. Do not build on it. Do not return to it in segments 2, 3, or 4 no matter how good the
opportunity looks. It pays off at minute 57 and it pays off better for having been left alone.

**Handoff:** "So a tool produces structure. The next question is where the structure comes from —
and that's exactly one place."

#### Segment 1 Plan B

| If | Then |
| --- | --- |
| Generation is slow (>90s) | Use §3. Switch to `/provider ollama`, name it as the lesson, and let the generation re-run there. This is the best possible thing that can happen to your cold open |
| Generation fails or the CLI errors | Stop. Do not retry live. Go to the pre-captured audit line (below) |
| Everything is broken | Screenshot tab: the numbered preview and the save prompt |

The pre-captured fallback, run from inside PowerGenAI with the `!` native prefix — the audit record
from last night's dry run:

```
!Get-Content /home/learner/.local/share/powershell/Modules/PowerGenAI/Logs/buildfeature-audit.jsonl -Tail 1 | ConvertFrom-Json | Select-Object timestampUtc, command, decision, provider, attempts
```

Verbal bridge: *"I ran this last night, and it left a record — which, hold that thought, is the
other half of segment four."* The bridge is stronger than the live demo was going to be. Use it
without embarrassment.

---

### 6.2 — Segment 2: The Monolith Has One Door (12:00 – 22:00)

**On screen:** `02-the-monolith-has-one-door.md`. Start on the lesson; the demo lands in the middle.

**The lesson opens on the running example, and it is literally your demo.** Step one is
`/summarize-log` against the DoD gateway at `api.genai.mil`; then `/provider ollama`; then the
identical command against a laptop serving a model on `localhost:11434`. Different organisation,
different wire format, different model — **the command file did not change.** Say that sentence
before you say the words "choke point", and the term arrives as a name for something they have
already seen rather than as jargon they have to hold.

**The fundamental first.** Every AI call in the application goes through one resolved choke point.
No endpoint constants exist anywhere else in the codebase — they live in exactly one file,
`Private/Get-GenAIProviderRegistry.ps1`, and every request target is resolved from it. The `flow`
fence is that path; the `compare` fence is what the alternative looks like, which everyone in the
room has already lived through: base URLs scattered across a dozen modules, three of which someone
updated during the last migration.

**What the choke point buys you — the `reveal` fence has four, and they are the whole segment:**

1. **Swappable backends.** Four providers today: `stark` (the `api.genai.mil` gateway, the default),
   `ollama`, `openwebui`, and `claude`. Swapping them is a runtime command, not a rebuild.
2. **Testability.** You can substitute the transport, which is why 225 test files can assert on
   1,832 behaviours without ever making a network call.
3. **One place to enforce policy.** Redaction, audit, refusal, retry — you write it once, at the
   door, and it cannot be bypassed by a caller who didn't read the docs, because there is no other
   way out of the building.
4. **One default, one owner.** The default model name resolves from a single function, so no call
   site needs to name a model — and one that names it anyway is a bug with a recognisable shape.
   This is the fence's fourth card and it is the one that pays off the lesson's second step, *the
   one that got left behind*: the hardcoded model that keeps working, quietly and correctly, against
   last year's endpoint. Nothing crashes; nothing tells you. **A crash would have been a gift.** If
   you have a spare thirty seconds anywhere in this segment, spend it there — it is the beat that
   makes non-engineers in the room understand why this matters.

**The demo, mid-segment.** Start with the bare listing — instant and offline:

```
/provider
```

```
Providers (active: claude):
   /provider claude     Claude Code CLI (claude -p; uses your logged-in CLI auth)
   /provider ollama     Local Ollama (POWERGENAI_OLLAMA_URL overrides http://localhost:11434)
   /provider openwebui  OpenWebUI (requires POWERGENAI_OPENWEBUI_URL + POWERGENAI_OPENWEBUI_KEY)
   /provider stark      DoD api.genai.mil gateway (default)
```

Then the switch. This is the segment's centrepiece; slow down and narrate each command.

```
/provider ollama
/models
/model llama3.1:8b
```

The switch prints `• Provider: ollama. Check /models and /model for a matching model id.` — and that
second sentence is a teaching moment: the choke point moved the *transport*, but the model id is a
separate concern, so you name a model the new backend actually serves. `/models` lists what the
Ollama box has. Then ask it one short question — twenty words, not a paragraph — and let the room
watch a different machine answer.

**If you staged a log in pre-flight (§4, T-24h item 8), make that question `/summarize-log <path>`
instead.** Then the demo stops illustrating the slide and simply *is* it: the same command they met
in segment one, the second backend, no other change. Say "same command" as you press Enter. If you
did not stage a log, ask a plain question and say the sentence instead — `/summarize-log` pointed at
a file that does not exist returns a usage message, and a usage message on the projector is a worse
outcome than a spoken line.

Then come home:

```
/provider claude
```

**Do not skip the "come home" step.** Segments 3 through 5 assume the `claude` provider, and leaving
the class on `llama3.1:8b` will cost you time you'd rather spend on segment 3.

**The 2001 hook.** The monolith doesn't care who touches it — ape, astronaut, or your unit tests.
Note that the line is printed in the lesson's **opening step**, right under the two-backends hook, so
it is on screen early whether you say it early or not. Best practice is to let it sit there unread
and deliver it aloud over the `flow` fence, immediately before the `/provider` switch, so the switch
is the punchline's evidence. If the room reads ahead and you lose the timing, say it at the top and
let the switch land on "same slab, one surface" instead.

**The `decision` fence — "where does this call go?"** — is a good place to take the room's first
question. Budget a minute for it. If nobody asks, name the answer yourself: it goes to one file, and
the reason you can answer that in one breath is the entire segment.

**Handoff:** "One door in. Now — what do you send through it? Because that's where most of the
engineering actually is."

#### Segment 2 Plan B

| If | Then |
| --- | --- |
| Ollama is unreachable — `/models` errors | **This is still the lesson.** One door means one error, in one place, with one thing to check. Say that, switch back to `claude`, and move on. It costs you fifteen seconds. (It was reachable from the container at last check, so this is unlikely) |
| The TUI never started | Mode B (§4.4): `Set-GenAIProvider -CommandInput ''` prints the same listing from a bare shell, and `... -CommandInput 'ollama'` performs the same switch |
| You'd rather not risk it at all | Show the registry file itself (below). It is arguably the *better* visual and it is entirely offline |
| The terminal is gone | Screenshot tab: the `/provider` listing. Or open the README excerpt committed with the track in the certstudy repo at `content/tracks/ai-tool-development/sources/powergenai-readme.md` |

The offline visual, which is genuinely strong — every endpoint the application can ever reach, on
one screen:

```
!Get-Content /home/learner/.local/share/powershell/Modules/PowerGenAI/Private/Get-GenAIProviderRegistry.ps1 -TotalCount 40
```

Verbal bridge: *"Every URL this application is capable of talking to is on this screen. All of them.
That's what one door means, and it's why the swap is a command instead of a project."*

---

### 6.3 — Segment 3: My Mind Is Going (22:00 – 35:00)

**On screen:** `03-my-mind-is-going.md`. This is the craft segment and it has the most room — 13
minutes. It is also the segment attendees will still be thinking about on Monday. Protect it.

**Open on the failure, not the thesis.** The lesson's first step is `/summarize-log` again — the same
command, the third time they have seen it — and this time the answer is confidently wrong:
forty-one failed binds for `svc_backup` on DEPOT-SQL-02, reported as a likely credential problem,
recommend investigating. Say "same command" as it comes up. Then the turn:

> "The vulnerability scanner hits that host every hour and produces about sixty failed binds each
> time. Forty-one is a quiet afternoon. Nobody told the model that."

Say those sentences before you say the word "context". A mixed room follows a wrong number
instantly and follows "context engineering" not at all — and the number is doing the teaching, so
give it the beat. *Confident, specific, and wrong* is also the exact setup segment 4 pays off, so
land the phrase.

**Then the thesis, hard:** prompt engineering is the small part. What separates a toy from a tool is
everything *around* the prompt — and the `compare` fence draws that line precisely: wording the
instruction versus deciding what the model can see. The second one is what most "the model is
useless at our stuff" problems actually are.

The `reveal` fence then names the five sources that compose the standing prompt, in the fixed order
they are assembled — the persona last, so its instructions are the most recent thing the model reads.
Give each one sentence, no more:

- **Standing instructions** (`POWERGENAI.md`) — global plus one per working directory. Facts about
  *this* host or project that belong in every turn. **The scanner window goes here** — point at that
  card and say so, because it closes the loop you opened ninety seconds ago.
- **A role** (`/role`) — a markdown persona whose body becomes part of the system prompt. Two ship:
  `ops-analyst` and `ps-engineer`.
- **The memory index** — every remembered fact's name and summary, capped at 8000 characters, so the
  model always knows what *exists* before it knows any detail.
- **The facts for this turn** — the full bodies of up to three facts scored relevant to what you just
  typed, capped at 6000 characters. This is the card relevance selection lives behind.
- **One-shot attachments** (`/attach`) — a file staged with `/attach` rides along with the next
  message and then stops. Context, not memory. Up to 200KB.

**Relevance selection is the segment.** An index of *what you've told it* rides into every prompt on
every turn, capped at 8000 characters. But the full bodies of only the facts **relevant to what you
just typed** are injected — up to 3 facts and 6000 characters, scored against your message. That is
the `flow` fence, and it is the idea attendees should leave with: you cannot afford to send
everything, so the interesting engineering is deciding what to send *this turn*.

Two details that make it credible rather than magical:

- The scorer weighs a fact's `triggers:` line heaviest, then its name and description, then its
  body. It matches **words, not meaning**, so it will miss — and the product ships an escape hatch
  (`/recall <name>`) precisely because the authors knew it would miss. Say that out loud. An eval
  story that admits its own failure mode is the one people believe.
- Only the message you **type** is scored. A file you staged with `/attach` is sent to the model but
  never scored — because a 200KB attachment would otherwise drown out your own twelve words and make
  recall least precise exactly when the prompt is largest.

**The `sim` fence is the running example, fixed.** Everything so far in this segment has been the
failure; this is the one visual that shows the repair, and it steps the same scenario end to end —
you ask whether DEPOT-SQL-02 is in trouble again, the scanner-window fact scores on its trigger
words while another falls under the threshold and is dropped, the standing prompt assembles in order,
and the model answers *already knowing that sixty failed binds an hour is the baseline here*. Step
it rather than talking over it. Its closing line — **nothing reached the model invisibly** — is
exactly what `/context` and the `Recalled:` line are about to prove live, so read it aloud and then
go to the terminal.

**The demo.** Three commands, and the middle one is the payoff.

```
/memory list
```

Six columns: name, type, scope, source, age, and recall count with recency (`x3 12d`, or `never`).
Point at the **source** column — `human` for anything you wrote, `distilled` for a model-proposed
fact you approved. The tool always knows which facts a model authored rather than you.

Then show one as what it actually is — a file:

```
/memory show class-lab-gateway-listens-on-port
```

This prints the fact's type, scope, source, its `triggers:` line, **its path on disk**, and its body.
The path is the point: *"This is a markdown file. You can open it in vim. You can `git log` it. There
is no database, and there is no vendor."*

Then the before/after — the beat that makes the room *feel* it. Ask a question whose answer is in a
fact, and let them watch the dim line appear above the reply:

```
Recalled: class-lab-gateway-listens-on-port
```

Say: *"It didn't know that. It knows it now because I told it once, three days ago, and a scorer
decided this sentence was the moment to bring it back."*

If you seeded the optional scanner fact (§4.3), use *that* one here instead and ask the slide's own
question — **"is DEPOT-SQL-02 in trouble again"**. The answer comes back with the baseline in it, the
`Recalled:` line names the fact that put it there, and the segment closes the loop it opened: the
model was wrong at minute 22 for exactly one reason, and you just fixed it with a sentence you typed
once.

Then close the loop with the meter:

```
/context
```

It prints the context window as a bar and percentage, the history cost, and — the line to read aloud
— `standing: ~N tokens (POWERGENAI.md + memory index + last turn's recalled facts + role; never
trimmed)`. **Never trimmed** is the phrase. Standing context is not history; it does not age out
when the conversation gets long. That is a design decision with a cost, and naming the cost out loud
is what makes it engineering rather than a feature list.

One honest caveat if it comes up: `/context`'s standing figure reflects the **most recent turn's**
recall, so it reads 0 before your first message of a session. Don't be surprised by it on stage.

**The step most presenters skip, and shouldn't — `What you forgot was in the window`.** HAL reads
Dave and Frank's lips through the pod window: they thought they had stepped outside his context and
they were still inside it. One line, and then the part that is actually a governance argument —
HAL's malfunction was not madness. He was built to report accurately and separately instructed to
conceal the mission's true purpose, with nobody in the loop to reconcile the two. **Contradictory
standing instructions, in a file nobody re-reads, is a bug you can ship.** That sentence is the best
reason in the deck to keep `POWERGENAI.md` short and to re-read it, and it is the beat non-engineers
remember, because they have all seen a policy document argue with itself. Twenty seconds. If you are
cutting segment 3 for time, cut somewhere else.

**The 2001 hook — handle with care.** HAL's deactivation as context loss. "My mind is going. I can
feel it." **Play it straight.** It is a death scene, and pushed for laughs in a room that hasn't
warmed up it reads as tasteless. Say the line as a description of the failure mode — a system losing
the context that made it useful — and let the audience supply whatever humour they want. Do not do
the voice. If the room is genuinely warm, half a beat of the voice is fine. In a 9am
mandatory-training room, just say the line and go straight to `/context`. The fundamental survives
the hook's removal completely; the hook does not survive a room that isn't with you.

**Handoff:** "So we can control what goes in. Segment four is about controlling what comes out — and
what it's allowed to do."

#### Segment 3 Plan B

| If | Then |
| --- | --- |
| The model call is slow | §3 — switch providers and name it. Recall works identically on either provider, which is itself a nice callback to segment 2 |
| The `Recalled:` line doesn't appear | The demo's visual is gone. Fall back to `/memory show` + `/context` (both offline, both instant) and use the screenshot for the recall line |
| The TUI never started | Mode B (§4.4). `Set-GenAIMemory -CommandInput 'list'`, `... 'show <name>'` and `Set-GenAIContext -CommandInput ''` all run from a bare shell — verified. You lose only the `Recalled:` line |
| Nothing works at all | `/memory list`, `/memory show`, and `/context` are **all offline**. You can teach this entire segment with no network. Say the thesis, show the files, show the meter |

Verbal bridge if you're on the offline path: *"The whole point of this segment is that context lives
in files you own, not in someone's service — so let me just show you the files."*

---

### 6.4 — Segment 4: I'm Afraid I Can't Do That (35:00 – 46:00)

**On screen:** `04-im-afraid-i-cant-do-that.md`. This segment carries the deck's best visual and
needs the least terminal time. It is also the segment you compress when you're behind (§8).

**Open on the recommendation.** The lesson's first step is `/summarize-log` a fourth time, and this
time the summary ends in an instruction: *the auth service on DEPOT-SQL-02 is failing, restart it.*
Calm. Specific. Plausible. And DEPOT-SQL-02 is a production database host.

Then ask the room the only question this segment cares about — **who decides** — and leave a beat
before you answer it. Note what the question is *not*: it is not whether the model was good enough.
Getting that separation in early is what stops the whole segment being derailed by "but the models
are getting better."

**The AE-35 unit — this is the segment's centrepiece, and it has its own step.** HAL reports that the
AE-35 antenna unit will fail within seventy-two hours. A specific part, a specific window, delivered
in the same even voice he uses for the time of day. Dave and Frank go outside, pull the unit, and
test it. It is fine. Nothing is wrong with it.

That is the entire validate-before-you-act argument, and it beats any diagram in the deck for three
reasons worth naming out loud:

- The report was **high quality** — confident, precise, well-formatted, and wrong.
- It was **indistinguishable in tone** from every report that was right. Tone was never a signal, so
  no amount of reading carefully would have caught it.
- Acting on it **cost them a spacewalk**, and the second one cost Frank. The failure was not the
  wrong report; it was the absence of anything between the report and the airlock.

Deliver it flat, in about twenty seconds, and land on one sentence: ***"Model quality was never the
variable."*** Then carry it straight into the `decision` fence, which says the same thing in
engineering terms — the question is not "is the model good enough", it is "does acting on this change
something outside the conversation". The lesson prints that callback on screen for you, right under
the fence: *the AE-35 report was high quality.* Read it.

Two notes on delivery. This is the room's easiest 2001 scene — almost everyone knows it, and unlike
the deactivation in segment 3 it carries no tonal risk at all: nobody dies in it, the machine is
simply wrong. It is the one hook you can lean on without care. And do not editorialise about HAL's
motives here; whether he lied is a different segment's question (segment 3's contradictory standing
instructions). Here he is just a system that was confidently, precisely incorrect, which is the only
part that transfers to the room's own tools.

**The fold — say it once, cleanly, over the `compare` fence.** Structured output and the trust
boundary are the same idea arriving twice. You demand structure *so that you can inspect it*; you
build the gate *so that you can stop it*. Structure without a gate is a nicely formatted mistake. A
gate without structure has nothing to inspect. The fence puts it in one line — *"I updated the config
and cleaned up the handler"* has nothing to parse, nothing to diff, and **nothing to refuse** — which
is the sentence that connects this segment back to segment 1 for anyone who missed it there.

**Let the `sim` fence do the work.** The step-through of the `/apply` gate chain is the highest-value
visual in the deck. Step it in front of the room rather than talking over it:

> generate → critique → syntax-gate → diff → human confirm → auto-checkpoint → write

Two details worth stopping on. **The syntax gate is a hard abort, not a warning** — a PowerShell
parse error aborts the whole apply, and the run is audited as an error. And **the checkpoint happens
before the write, automatically**, printing the undo id: `Checkpoint #7 saved (undo: /checkpoint
restore 7)`. The undo net is not something you have to remember to deploy.

**The sentence that must be exactly right:** generated code is **never executed** by any of these
pipelines. `/apply` only writes files. `/buildfeature`'s validation is static — AST parse, command
and parameter resolution against your real session, gateway body-schema checks, plus an advisory
critique from a fast model. `/task plan` generates a plan and executes nothing.

**The one carve-out — get this precisely right, it is the sharpest detail in the codebase.**
`/task verify` is the only thing the orchestrator ever executes, and it runs a **human-authored**
command — the model never authors it and never runs it. It sits behind three gates:
`POWERGENAI_ENABLE_VERIFY` (a master switch, **off** by default and unset on IL5), a per-task
`verify enable`, and a typed `run` confirm. Editing the verify command *resets* that typed confirm,
so the next run re-asks. Do not soften this into "it can run tests"; the precision is the point, and
an audience that catches you overclaiming here will discount everything else you said.

**The `reveal` fence — four rules no profile relaxes.** PowerGenAI ships an `il5` profile and an
`open` profile, and `open` relaxes accreditation artifacts only. Four things are identical in both,
and a test asserts it:

1. Every write stays behind a human confirm (`/apply`, `/buildfeature`, `/task run`).
2. Model output is never piped into `/run` or `!`.
3. Generated code is still statically validated before `/gauntlet` executes it.
4. A distilled memory never overwrites a human-authored fact.

The framing that makes these land: these four protect *the person at the keyboard*, not the
accreditation. That is why no profile relaxes them. A control you'd turn off for convenience was
never a control.

**The demo — short, offline, and it closes segment 1's loop.** Read back the audit record of the
`/buildfeature` you refused at minute two:

```
!Get-Content /home/learner/.local/share/powershell/Modules/PowerGenAI/Logs/buildfeature-audit.jsonl -Tail 1 | ConvertFrom-Json | Select-Object timestampUtc, command, decision, provider
```

The `decision` field reads `aborted`. Say:

> "I said no at minute two. That no is in an append-only log with a timestamp and a user. The gate
> isn't just honoured — it's *recorded*. Which means someone can audit the refusals, not only the
> approvals."

That is a better governance argument than any slide, it costs fifteen seconds, and it requires no
network.

**The number that ends the argument**, if you want one — state it, don't demo it (the container's log
only has last night's dry run in it). On the machine PowerGenAI was developed on, that audit log holds
**210 recorded `/buildfeature` runs: 202 aborted, 8 failed, and zero saved.** The developer said no,
or the pipeline refused, every single time. Be scrupulous about the provenance: this is one
developer's local runtime log, not a committed artifact and not a survey — the log directory is
gitignored. But it does answer the question people are actually asking, which is whether the confirm
prompt is a formality that everyone reflexively types `y` at. On the evidence available, it is the
opposite: refusal is the *normal* outcome, and the interesting work is deciding what's wrong with the
draft.

**The second hook — the line, inverted.** The lesson's closing step is `Dave says it to HAL`: HAL
said "I'm afraid I can't do that" and it stuck because *the machine* was the one holding the gate.
Build your tool so it runs the other way. It is the segment's title and it is worth one clean line
over the `reveal` fence — but it is the secondary beat now, not the strongest one, and you should not
spend on it what you spent on AE-35. The failure mode here is not offence, it is **earnestness**: the
moment you start justifying the gate for ninety seconds you have turned a joke into a policy briefing
and lost the room. Make the point and go.

**Handoff:** "So we can shape the input and gate the output. Last question: how do you know any of it
is actually *working*?"

#### Segment 4 Plan B

Nothing in this segment needs the network. The `sim` fence is the demo; the audit line is local.
If you are **ahead of schedule** and want a live `/apply`, one caution: keep the target file at the
**root** of the session working directory, not in a subdirectory. `/apply` builds its file paths with
Windows separators, and a nested path in the Linux lab container will not resolve where you expect.
A single root-level scratch file is safe. If you're not ahead, skip it — this is the first thing on
the cut list.

---

### 6.5 — Segment 5: Circle of Life (46:00 – 60:00)

**On screen:** `05-circle-of-life.md`. Fourteen minutes, and the recursion at the end is not
optional (§8).

**Open on the running example, one last time — and this is where it pays off.** The lesson's first
step is you editing a single line of the `/summarize-log` instruction. That line is real: the shipped
file ends its instruction with *"Be concise and prioritize actionable findings."* You change it to
something you like better, you run it, and the summary reads better.

Then ask it exactly this way, and then stop talking:

> **"Is it better, or did I get a good roll?"**

That question is the segment. Everybody in the room has changed a prompt, liked the output, and
shipped it — engineers and non-engineers alike — and none of them knew which of the two had happened.
Let the silence sit before you rescue them with the answer.

Then HAL's own version of the same mistake: he states on camera that no 9000 computer has ever made
an error. That is a **service record, not a measurement** — nobody ever ran the same task twice.
Six words, then move to the fence.

**Evals first — the fundamental.** You changed the prompt. Is it better? Most teams answer that
question by reading one output and feeling good. `/gauntlet` exists to make prompt changes
*measurable*: it generates against a spec, executes the result, and scores it against declarative
assertions.

**The `compare` fence — anecdote vs three samples — is the most transferable idea in the class.**
`/gauntlet` defaults to **three samples per spec**, and the reason is in the code's own
documentation: the same prompt measured **5/5 and then 3/5 on consecutive runs** during development.
One run is an anecdote. `--samples 1` is allowed but you have to ask for it. Say the general form
out loud, because it's what they take to their own project: *a non-deterministic system needs a
sample size, and the number 1 is not one.*

**The `bars` fence — the real scores.** Use the real data, not illustrative numbers. Spec
`05-configparse` — two cycle detectors plus exact diagnostics — scored **0/10 on the dev model**.
Ten attempts, zero passes. That number is doing important work: it is proof that the harness can
say "no," which is the only reason to believe it when it says "yes." A benchmark everything passes
measures nothing.

**The demo — offline, instant, and it prints the governance line verbatim:**

```
/gauntlet list
```

You get the pack, its ten specs with their case counts, and then the line that is the whole segment:

```
  backend: NOT AVAILABLE - POWERGENAI_ENABLE_GAUNTLET is not set. The gauntlet executes
  model-authored code and is off by default; set it deliberately, on a host where that has
  been approved.
```

(It prints as one long wrapped line — read it aloud rather than expecting the room to parse it.)

Then make the three points it contains:

1. `/gauntlet` is **the one command in the product that executes model-authored code** — and it is
   inert unless two environment variables are set deliberately.
2. It **names the isolation it requires** rather than choosing one for you. There is no default,
   because the tool will not pick an isolation level on your behalf.
3. It **refuses rather than degrades.** There is no fallback that quietly runs generated code as you.
   Every failure path is a refusal with a reason.

And the third gate: even fully configured, it asks you to type the word `gauntlet` — not `y` — on a
screen that doubles as the cost preview, showing the isolation, the prompt's hash, the model, and
the exact number of gateway calls you are about to spend. Note the benchmark packs themselves are
**data, never code** — declarative assertions in `.psd1`, evaluated by the harness. That is the same
structured-output principle from segment 1, applied to the test suite.

> **Pre-empt the sharp attendee.** Someone who was awake in segment 4 will say "you told us
> `/task verify` was the only thing that executes." Both statements are true and the distinction is
> the whole governance model: `/task verify` executes a **human-authored** command and is the only
> execution path in the orchestrator; `/gauntlet` is the only command anywhere in the product that
> executes **model-authored** code, which is precisely why it carries three gates instead of one.
> If you get this question, thank them for it — it means the segment landed.

**Then `/buildfeature` and what compounds** — the `flow` fence. The pipeline you saw at minute two,
now with a name for each stage. And the compounding argument, which is the real reason this segment
exists: once a tool can add commands to itself under a gate, the cost of the *next* command falls —
and, more usefully, the cost of *rejecting a bad one* falls too, because the pipeline does the
parsing, resolution, and review before a human ever looks.

Be careful with the compounding claim: say that the capability compounds, **not** that some
percentage of these 48 commands was machine-written. You don't have that number and the audit log
from §6.4 points the other way.

**The recursion — the payoff. Minute 56-ish.** Take the fourth wall down. Four layers, stated
plainly, as bookkeeping rather than revelation:

> AI helped build PowerGenAI. PowerGenAI writes its own commands with AI. AI helped build the
> certstudy platform I've been projecting from for the last hour. And AI helped write this material —
> including the slide I told you about at minute nine.

Then the sentence that makes it a thesis instead of a party trick, and it is the *only* part of this
you must not paraphrase loosely:

> "Every one of those layers went through a human who read it and said yes. Which is segment four's
> argument, arriving from the other direction."

Then **stop**. Do not add a fifth layer. Do not say "it's turtles all the way down." Do not observe
that it's meta.

**Then the five fundamentals.** The `reveal` fence lists them as takeaway cards — a tool returns
structure, one door, context is the product, the human holds the gate, measure or you are guessing.
Read the card titles and nothing else. The room has just had all five demonstrated; re-teaching them
here is the most common way presenters lose their last three minutes.

**Then Daisy Bell — the deck's actual last step, and the setup for your close.** It is not an
epilogue to the recursion and it is not a curtain call. HAL sings it while Dave pulls his boards.
Clarke put it in the film because he had watched an IBM 704 at Bell Labs sing it in **1961** —
genuinely the first song a computer ever sang. Real computing history, fifteen seconds, and the
gentlest possible landing after an hour about machines being confidently wrong.

The reason it is in the lesson is the last idea in the class: it was **small, complete, and it
worked.** That is the whole argument for what they should do next.

**Close on Monday, not on the joke.** The last thing out of your mouth is the room's next action, and
Daisy Bell has just handed you the line for it:

> "So don't start with a planner. Start with a skill."

A folder, a `SKILL.md`, a frontmatter block, an instruction body — that turns a prompt you retype
every week into a command with a name. Then measure it. Then gate what it writes. That first one is a
Monday-morning job, everything above it is the same shape repeated, and it is exactly what the
hands-on hour opens with. Send them at that.

**Order matters and it is easy to get backwards:** recursion payoff → the five-fundamentals `reveal`
→ Daisy Bell → the Monday action → stop. The recursion is the thesis, the song is the exit, the
Monday action is what they leave with. Nothing goes after it — no demo, no summary slide, no "any
questions" that turns into four minutes.

#### Segment 5 Plan B

| If | Then |
| --- | --- |
| `/gauntlet list` fails | It shouldn't — it makes no network call and executes nothing, and it was verified running from a bare shell with no session at all (`Set-GenAIGauntlet -CommandInput 'list'`, Mode B). If PowerGenAI itself is down, the pack file is committed with the track at `content/tracks/ai-tool-development/sources/gauntlet-pack-scripts.psd1` |
| The terminal is gone entirely | The `bars` fence has the real scores and the lesson prose carries the gates. **Segment 5 does not require the terminal.** Teach it from the deck |
| You are out of time | See §8. Cut the `/gauntlet list` demo, keep the last two steps. The numbers are on the slide |

---

## 7. Demo inventory

| # | Seg | Demo | Live model call | Duration | Plan B |
| --- | --- | --- | --- | --- | --- |
| D1 | 1 | `/buildfeature` cold open, answer `N` | **Yes** | 60–120s | Pre-captured audit line from last night's dry run; then screenshots |
| D2 | 2 | `/provider` bare listing | No | 10s | Screenshot |
| D3 | 2 | `/provider ollama` → `/models` → `/model` → one prompt (make it `/summarize-log` if you staged a log, §4 T-24h 8) → `/provider claude` | **Yes** | 60–90s | Show `Get-GenAIProviderRegistry.ps1` instead — every endpoint on one screen |
| D4 | 3 | `/memory list` | No | 15s | Screenshot |
| D5 | 3 | `/memory show <name>` | No | 15s | Screenshot; the file path is the point |
| D6 | 3 | Before/after question → `Recalled:` line | **Yes** | 30–60s | Screenshot of the recall line; drive the point from D5 + D7 |
| D7 | 3 | `/context` meter | No | 15s | Screenshot |
| D8 | 4 | Audit log read-back (`decision: aborted`) | No | 20s | Screenshot; or simply state it and quote the 202-of-210 figure from §6.4 |
| D9 | 4 | *Optional* live `/apply` on a root-level scratch file | **Yes** | 90s+ | **Cut it.** First item on the cut list |
| D10 | 5 | `/gauntlet list` | No | 20s | The pack file is committed with the track sources |

**Three live model calls in the whole hour** (D1, D3, D6), plus one optional. That is deliberate.
Seven of ten demos are entirely offline, which is why this class survives a dead network — and
saying that to the room in segment 2 is itself a good line.

**Those same seven also survive a dead TUI.** D2, D4, D5, D7, D8 and D10 — plus `/doctor` and
`/skills` — were each verified running as plain cmdlets from a bare `pwsh` with no REPL, no session,
and no network (§4.4, Mode B). If the interactive UI refuses on the day, you lose the `Recalled:`
line and nothing else on this table.

---

## 8. Timing recovery

Check the clock at **22:00** (should be starting segment 3) and at **46:00** (should be starting
segment 5). Those are the two places recovery is still cheap.

### Cut in this order

| Order | Cut | Buys | Cost |
| --- | --- | --- | --- |
| 1 | D9 — segment 4's optional live `/apply` | ~2 min | None. The `sim` fence already steps the chain better than the terminal does |
| 2 | D3's model call — do the `/provider` listing, *say* the switch instead of performing it | ~90s | Real but survivable. **Do not cut this if you have already used the switch as a recovery** — then it's already been performed and the segment is intact |
| 3 | D1's wait — pivot to the pre-captured audit line the moment it looks slow | ~90s | None if you take it early; painful if you take it at 80 seconds of spinner |
| 4 | D6's second model call — keep D4, D5, D7 and the thesis | ~1 min | Meaningful. This is the last cut before you start damaging the class |
| 5 | D10 — `/gauntlet list` | ~30s | Small. The `bars` fence carries the numbers |

### Never cut

- **Segment 3's context-sources beat.** It is the craft segment and the reason the class is worth an
  hour. If you must, take the time out of segment 4 — that is what segment 4 is for.
- **Segment 4's AE-35 step.** When you take time out of segment 4, take it from the carve-out detail
  or the 202-of-210 number, not from here. AE-35 is twenty seconds and it is the segment's argument;
  the `sim` fence steps a gate chain, but AE-35 is the reason anyone wants one.
- **Segment 5's last three steps.** The recursion payoff, the five-fundamentals `reveal`, and Daisy
  Bell into the Monday action. If you arrive at 57:00 with six minutes of material, skip straight to
  those three and let the room have the ending. An hour that ends on the payoff and skipped a demo is
  a good class. An hour that ran every demo and got cut off mid-recursion is not.
- **The `/summarize-log` thread, in every segment.** It costs a sentence each time and it is what
  holds the hour together for the non-engineers in the room. It is never the thing to cut, because
  cutting it saves five sentences and costs the whole spine.

### If you are running *short*

Do not pad the satire — that is the fastest way to make it stop working. Better: open the floor after
segment 4's `reveal` fence (governance questions are the ones people actually have), or show a
`SKILL.md` body live with `/skills code-review`, which previews the hands-on hour and takes as long
as you want it to.

---

## 9. Delivering the satire

The jokes are load-bearing. Each one is the mnemonic for the point it jokes about — HAL's "I'm afraid
I can't do that" *is* the human gate, stated backwards — and that is the standard every bit has to
meet. Two rules govern all of them:

**A gag whose setup is longer than the point it carries is cut.** No exceptions, no matter how much
you like it.

**If you drop one, don't announce it.** "I had a joke here but we're short on time" is worse than
both the joke and the silence.

**And know which ones are not jokes.** Three beats in this table are 2001 references delivered
completely straight — AE-35, "my mind is going", and Daisy Bell. They are arguments and endings, not
gags, and playing them for laughs is the one reliable way to make them fail. The table's "drop it
when" column reflects that: the ones that are load-bearing arguments are the ones you never drop.

| Hook | How to land it | Drop it when |
| --- | --- | --- |
| **S1 — bone to spaceship** | One line over the `flow` fence. Name the bone as the first tool and let the cut do the work. Never explain it | Never — it's one sentence and it costs nothing. But don't repeat it |
| **S1 — planting the 4th wall** | Flat aside, no smile, then move on instantly. Do not build on it in segments 2–4 | Never drop the *plant* — but if the room is cold, deliver it as a plain fact rather than a wink. It lands harder at minute 57 for having been unfunny at minute nine |
| **S2 — the monolith doesn't care who touches it** | Say it over the `flow` fence, then immediately perform the `/provider` switch so the switch is the evidence | Drop it if you're already mid-recovery. Then the *recovery* is the line and the gag is noise on top of it |
| **S3 — "my mind is going"** | **Straight, not funny.** It's a death scene. Describe it as the failure mode and let the audience decide whether to laugh. Do not do the voice | Drop it entirely in a cold or mandatory-attendance room. The fundamental — context is the product — is completely intact without it |
| **S4 — the AE-35 unit** | Twenty seconds, flat, straight into the `decision` fence. **This one is not a joke and must not be delivered as one** — it is the segment's argument. Land on "model quality was never the variable" | **Never.** It is segment 4's centrepiece and the safest 2001 beat in the deck — no tonal risk, and the room already knows the scene |
| **S4 — the line, inverted** | One line over the `reveal` fence, then straight to the audit log. The risk is earnestness, not offence. Secondary to AE-35 — don't spend equally on both | Drop it when you're behind. AE-35 and the `sim` fence make the point unaided |
| **S5 — the recursion** | Deadpan bookkeeping. Four layers, name the human in each, stop | **Never.** This is the payoff and it's the course's thesis |
| **S5 — Daisy Bell** | Straight and warm, *after* the recursion and the five fundamentals, as the setup for "start with a skill". The 1961 IBM 704 detail is true and worth its fifteen seconds | Drop the history if you're at 59:00; never drop "small and complete" or the Monday action it sets up |

**On the recursion specifically.** The two ways to lose it are smugness ("look how meta this is") and
overselling ("this changes everything"). Neither is funny and both undercut the argument, because the
argument is *modest*: a human read every layer. Say it the way you'd read a changelog. If you find
yourself pausing for effect, you have already lost it.

---

## 10. Anticipated questions

**"Can it write straight to prod?"**
No. There are exactly three write paths — `/buildfeature`, `/apply`, and `/task run` — and all three
stop at a human confirm. `/apply` takes an automatic checkpoint *before* it writes and prints the
undo id. Writes land in the active session's working directory, which a human chose. So "straight to
prod" would require someone to point a session at prod and type `y` — which is the same exposure
`git push` has always had. The tool didn't add a risk; it added a diff and a confirm in front of one.

**"What stops it going rogue?"**
Four rules that no profile relaxes, and a test asserts they're identical in both: every write is
human-confirmed; model output is never piped into `/run` or `!`; generated code is statically
validated before `/gauntlet` executes it; and a distilled memory never overwrites a human-authored
fact. Beyond that: generated code is never executed by the write pipelines at all — not by `/apply`,
not by `/buildfeature`, not by `/task plan` or `/task run`.

Exactly two things in the product execute anything, and the distinction between them is the
governance model, so state both. **`/task verify`** is the only execution path in the orchestrator,
and what it runs is a **human-authored** command — the model neither writes it nor runs it — behind
three gates, off by default and unset on IL5. **`/gauntlet`** is the only command anywhere that
executes **model-authored** code, which is exactly why it carries two environment gates plus a typed
confirmation and refuses rather than degrading when it can't name its isolation.

**"Does this work offline?"**
The tool does; the model doesn't. `/doctor`, `/memory`, `/git`, `/checkpoint`, `/session` and
`/gauntlet list` are all local — the git engine is pure PowerShell, so version control and memory
history work with no `git` binary on the box at all. Anything that produces a model *answer* needs a
model. But "a model" can be Ollama on your own network, which you watched me switch to in one command
at minute fifteen. Air-gapped is a provider question, not an architecture question — and that's only
true because of segment 2.

**"What about our data?"**
Three specifics. The triage collectors are read-only and run redaction before anything is sent —
nothing on the host is modified. `/context` tells you what the standing prompt costs and the
`Recalled:` line names every fact injected, so an answer is never silently shaped by something you
can't see. And the only things that leave the box are what you typed and what you deliberately staged
— attachments are explicit and capped at 200KB, and the relevance scorer ignores attachment text
specifically so a large file can't drag unrelated facts into your prompt. Memory itself is markdown
files on your own disk.

**"Did an AI write this class?"**
Yes — and this is segment 5's payoff, so if you get this question early, say "yes" and promise the
rest at minute 56. Don't spend it early. The full answer: AI helped build PowerGenAI; PowerGenAI
writes its own commands with AI; AI helped build the platform this is projected from; and AI helped
write this material. Every layer went through a human who read it and said yes — which is exactly
segment 4's argument arriving from the other direction. Deliver it flat. The interesting claim isn't
that AI wrote it, it's that the review step is what makes any of it trustworthy.

**"Which model is this? Is it ChatGPT?"**
Today it's running through the Claude Code CLI. The point of segment 2 is that the answer to this
question is a runtime setting, not an architectural commitment — and the product is deliberately
named for the capability rather than the vendor, because the gateway it targets onboards models from
several.

**"Why did it say 'JSON mode: unavailable'?"**
Because the CLI backend has no structured-response mode, so the pipeline used its fence contract
instead. Two paths to the same structured result, and it picks the one the backend supports. It's a
good illustration of segment 1: what matters is that the output is *structure*, not how the structure
was requested.

**"Who reviews the code it generates? What if it's wrong?"**
You do, at the confirm prompt, with a numbered listing and — when overwriting — a diff. Before you
see it, it has already been AST-parsed, had its command and parameter references resolved against
your real session, and been reviewed by a second, faster model whose critique is advisory only. If
that reviewer *couldn't run*, you're told so explicitly rather than being shown a silent zero
concerns — which is a nice detail to point at, because a review that fails quietly is worse than no
review.

**"Do I have to write PowerShell?"**
No. Every fundamental in this hour is language-neutral: one choke point, context as the product,
structured output, a human gate, measurable evals. PowerGenAI is the evidence, not the assignment.
Build it in Python — the five things you need to get right are identical.

**"Can I run this today?"**
The hands-on hour is next and it starts from zero. One thing to flag now so nothing surprises you:
what you're watching me use is my lab environment on my own hardware. In the hands-on hour you'll be
on `api.genai.mil` with your own issued keys in a dissolvable environment. Different backend, same
tool, same five fundamentals — and switching between them is, again, one command.

**"How do I make it forget something?"**
`/memory rm <name>`, which confirms first. Or delete the file — it's markdown on your disk. And
because every memory change is committed to a git repository the tool maintains, `/memory history`
and `/memory undo` work even on a machine with no git installed.

---

## 11. Two backends — do not conflate them when answering

You are on the **`claude`** provider in a homelab lab shell, with **Ollama** as the fallback. There
is no gateway key anywhere in your setup.

Students, in the hands-on hour, are on **`api.genai.mil`** (the `stark` provider) with their own
issued keys in a dissolvable environment, and they will set `POWERGENAI_PROFILE=open` because their
workstations aren't accredited.

This matters exactly once: when someone asks "what do I need to set up?", answer for *their*
environment, not yours. If you answer with what's on your screen you'll tell them there's nothing to
configure, and there is. Point them at the playbook's Section 0 and move on.

---

## 12. If everything is on fire

There are three independent things that could fail — the model, the TUI, and the terminal — and the
class survives each of them separately:

- **The model dies.** Seven of ten demos never needed it. Switch providers and name it as segment 2
  (§3), or run the offline set.
- **The TUI refuses.** Mode B (§4.4) runs the same seven demos as cmdlets from a bare shell, verified.
  The room cannot tell the difference except that there's no header.
- **The terminal is gone entirely.** Everything below.

Seven of the ten demos are offline, the two segments with the least terminal dependency (4 and 5) are
also the two that carry the strongest arguments, and every artifact you would have shown is committed
as a file:

- The lesson deck is the class. It was designed so the fences are the slides.
- Screenshot tab, second browser tab, in segment order.
- `content/tracks/ai-tool-development/sources/` in the certstudy repo holds the README excerpt, the
  CLAUDE.md excerpt, the gauntlet pack, and an example skill — open them in an editor tab.

And if the *platform* is gone too, you still have the five fundamentals and a whiteboard, which is
what you'd have had before any of this existed. Say the five things, tell the bone story, and give
them the Monday action. That's a class.

---

## 13. Appendix — the claims in this guide, and where they come from

Every PowerGenAI statement in this document was confirmed against `/Users/jasonpatton/power-genai`
before it was written down. If an attendee challenges one, this is where you look.

| Claim | Source |
| --- | --- |
| 636 commits, 48 public command files, 228 private functions, ~44,134 lines, 225 test files, 1,832 `It` assertions | Repo counts (`git rev-list --count HEAD`, `Public/`, `Private/`, `tests/`) |
| PowerShell **7.6+**, manifest fails fast under 5.1 | `README.md` Requirements; `CLAUDE.md` golden rule 1 |
| Action vs Prompt command types; 47 of the 48 `Public/` files self-register, **50** registrations (a few files register more than one command) | `Register-GenAISlashCommand -Type` at the bottom of each `Public/*.ps1`; `CLAUDE.md` golden rule 4. Recount with `grep -h '^Register-GenAISlashCommand' Public/*.ps1 \| wc -l` |
| `/summarize-log` is a real shipped command, registered **Prompt**: reads the last ~400 lines, redacts secrets, caps the body at 12,000 chars keeping the tail | `Public/Get-GenAILogSummary.ps1`; `Private/ConvertTo-GenAITextPrompt.ps1` (`Protect-GenAISensitiveText`, `-MaxChars 12000 -KeepTail`) |
| The instruction line segment 5 edits — *"Be concise and prioritize actionable findings"* | `Public/Get-GenAILogSummary.ps1` — the `$instruction` string literal, verbatim |
| One provider choke point; no endpoint constants elsewhere | `Private/Get-GenAIProviderRegistry.ps1`; `CLAUDE.md` golden rule 2 |
| Four providers: `stark` (default), `ollama`, `openwebui`, `claude` | `Get-GenAIProviderRegistry`; `README.md` Providers |
| `claude` provider = CLI shell-out, pure-chat, tools disabled, **buffered not streamed** | `Private/Invoke-GenAIBuildCall.ps1`; `README.md` Providers table |
| `/buildfeature` under `claude` uses the fence contract, not JSON mode | `Public/New-GenAIFeature.ps1` — `Kind -eq 'cli'` branch sets `$jsonMode = $false` |
| `/buildfeature`: static validation only, ≤3 retries, advisory fast-model critique, confirm-before-save, audit log | `Public/New-GenAIFeature.ps1`; `README.md` §`/buildfeature` |
| The critique announces when it *couldn't run* rather than reporting zero concerns | `Private/Get-GenAIFeatureCritique.ps1` (`$script:genAICritiqueFailed`) |
| `/apply` chain: critique → syntax gate (hard abort) → diff → `y/N` → auto-checkpoint → write; never executes | `Public/Invoke-GenAIApply.ps1`; `README.md` Git/checkpoints/AI-apply |
| 210 recorded `/buildfeature` runs — 202 aborted, 8 failed, 0 saved | `Logs/buildfeature-audit.jsonl` on the dev box. **Local runtime state — `Logs/` is gitignored**, so it is one developer's log, not a shipped artifact. Recount with `Get-Content Logs/buildfeature-audit.jsonl \| ForEach-Object { $_ \| ConvertFrom-Json } \| Group-Object decision` |
| Tests never hit the network (one documented exception: a hermetic child `pwsh` for the verify sink) | `CLAUDE.md` Test conventions |
| `/task verify` is the only execution path **in the orchestrator**; human-authored command; three gates; off by default and unset on IL5 | `README.md` Tasks — Governance; `POWERGENAI_ENABLE_VERIFY` row in Configuration |
| `/gauntlet` is the only command that executes **model-authored** code | `README.md` Highlights; `Public/Set-GenAIGauntlet.ps1` `.DESCRIPTION` |
| Four rules no profile relaxes | `README.md` Profiles — "What `open` does NOT change" |
| Memory: markdown files, index capped at 8000 chars, recall injects ≤3 facts / 6000 chars | `README.md` Memory; `CLAUDE.md` Architecture (recall section) |
| Scorer weights triggers heaviest; only typed text is scored, not attachments | `README.md` Relevance recall; `Private/Invoke-GenAIChatTurn.ps1` |
| `Recalled:` line prints in the TUI only | `Private/Invoke-GenAIChatTurn.ps1` — gated on `genAITuiActive` |
| `/remember` with no `--type` defaults to `project` → **workspace** scope, keyed to the working directory | `Public/New-GenAIMemory.ps1`; `README.md` Memory. Verified by running it: the file lands under `Memory/workspaces/<dir-slug>/` |
| A fact's derived name — e.g. `class-lab-gateway-listens-on-port` | `New-GenAIMemory.ps1:95–96`. Verified by running `/remember` and reading the printed name |
| Every `Public/` command is an exported cmdlet, callable with no TUI or session | `PowerGenAI.psm1` — `Export-ModuleMember -Function $public.BaseName`. Verified by running ten of them from a bare `pwsh -c` |
| `/doctor` reports **55** registered slash commands at runtime | Measured against the live registry after import: 50 registrations across the `Public/` files + 4 built-in skills + the built-in `/clear` in `PowerGenAI.psm1` |
| Headless (`-Prompt`) **does** honour `POWERGENAI_PROVIDER` | `Private/Invoke-GenAIHeadlessChat.ps1:38–39` — note `Start-GenAIChat` returns to it *before* its own provider block, so the headless helper does this itself |
| A failed headless turn emits **nothing** in `text` mode; only `-OutputFormat json` reports `ok:false` | `Invoke-GenAIHeadlessChat.ps1` `.DESCRIPTION`; verified by running a failing turn in both formats |
| Under `claude`, the displayed model id is the gateway default, not what the CLI runs | `Private/Resolve-GenAIClaudeModel.ps1` (non-claude candidates are skipped; falls back to `POWERGENAI_CLAUDE_MODEL`, else `sonnet`). Verified: headless JSON reported `gemini-3.1-pro-preview` under the `claude` provider |
| Claude-family ids are `sonnet`/`opus`/`haiku`/`fable` or an explicit `claude-*` | `Private/Test-GenAIClaudeModel.ps1` |
| `pwsh -c` launching refuses the interactive UI; the container terminal is 225x59 and renders the mascot | Observed in the running lab container |
| Memory store is a git repo; no `git` binary required | `README.md` History and undo |
| `/gauntlet`: three samples by default; the same prompt scored **5/5 then 3/5** | `Public/Set-GenAIGauntlet.ps1` `.DESCRIPTION`; `README.md` Highlights |
| `05-configparse` scored **0/10** on the dev model | `Gauntlet/packs/scripts/pack.psd1` spec list comment |
| `/gauntlet` gates 1 & 2 (env), gate 3 (typed `gauntlet`); refuses rather than degrades | `Private/Test-GenAIGauntletBackend.ps1`; `Public/Set-GenAIGauntlet.ps1` |
| Benchmark packs are **data, never code** | `Gauntlet/packs/scripts/cases/*.psd1` — declarative assertions only |
| Skills: a folder with `SKILL.md`; `context` from a fixed allowlist (`git-diff-staged`, `git-diff`, `git-status`, `repo-tree`) | `README.md` Skills; `Skills/*/SKILL.md` |
| `/attach` cap of 200KB; triage read-only with redaction | `README.md` command reference; Security notes (IL5) |

### Four things this guide deliberately does *not* claim

- **Do not say `/buildfeature` requires an HTTP provider.** The README says so at line 298, but the
  code disagrees — `Invoke-GenAIBuildCall` handles the `cli` provider explicitly and
  `New-GenAIFeature` branches for it. It works under `claude`, which is what your cold open depends
  on. (The README line is stale and should be fixed separately; don't fix it on stage.)
- **Do not promise token-by-token streaming during this class.** The `claude` provider is buffered.
  Streaming is real on the HTTP providers, but you are not demoing one.
- **Do not say the header shows which model answered.** Under `claude` it shows the gateway default
  unless you set one (§4). Fix it in pre-flight rather than explaining it on stage.
- **Do not present DEPOT-SQL-02, the 14:02 timestamp, the forty-one binds or the sixty-an-hour
  scanner baseline as measurements.** `/summarize-log` is a real command in this product; that log is
  not from this repository. It is the deck's worked scenario, written to be the one every ops person
  in the room recognises. Say exactly that if you are asked — the example does not need to be real to
  be true, and claiming it is real is the one thing in this hour that would cost you the room.
