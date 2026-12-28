# GridWatch Week 7: Optional AI Notes


## 01 · The Week 7 promise

**Goal:** an alert email can include a short AI-generated note for the technician. **If AI is disabled, unreachable, slow or otherwise unavailable, the normal email must still be attempted without the note.** A genuine SMTP or database failure is different: preserve the existing notification failure/retry behavior.

This week adds a small optional feature to a working notification system. The model does not decide whether a threshold was crossed, open work orders, close work orders, send email by itself or execute commands. Your existing business logic continues to do those jobs.

This guide follows the roadmap in the conversation and `docs/PLAN.md`. It is a learning and design guide, not a claim that the AI feature has been implemented. **Today is Stage 1 only.** Read later chapters to understand the direction; do not install all dependencies or rewrite the service immediately.

```mermaid
flowchart TD
 A["1. Ollama and measurement"] --> B["2. Spring AI adapter"]
 B --> C["3. Deadline, breaker, fallback"]
 C --> D["4. AI-off tests"]
 D --> E["5. README and demo"]
```

### The five stages and their proof

| Stage | What we change | Why | Proof before moving on |
|---|---|---|---|
| 1. Local model | Install Ollama; pull one model | Understand latency and output quality before Java integration | Model name, generated note, cold/warm timing and fact check |
| 2. Spring AI | Add a focused note-generation adapter | Keep AI-specific code separate from email/business logic | A controlled example produces an optional note |
| 3. Resilience | Add time budget, circuit breaker and empty-note fallback | AI failure must not block email | Slow/offline calls stop waiting within the chosen budget |
| 4. Failure testing | Exercise disabled, unavailable, slow and recovered AI | Prove graceful degradation rather than just happy startup | Fresh email arrives without AI note; no AI-caused DLQ traffic |
| 5. Documentation | README, architecture diagram and short demo GIF | Someone else can repeat the result | A new developer can follow setup and demonstrate both paths |

**Working sequence:** understand → measure → isolate → bound → test failure → document. There is no need to recreate the AWS server for the first local model experiment.

## 02 · The new concepts, in plain English

| Concept | Easy meaning | In GridWatch |
|---|---|---|
| Language model / LLM | A model that predicts and generates text from input | Writes a short optional summary |
| Ollama | A local runtime/API for running models | Serves the selected model on the laptop |
| Model | Downloaded learned weights and settings | `gemma3:4b` |
| Prompt | Instructions and facts given to the model | Two sentences based only on the work-order reason |
| Token | A piece of text the model processes | Not always a complete word |
| Context window | How much text the model can consider at once | A small limit is enough for one work order |
| Quantization | Store model numbers with fewer bits | Reduces file/memory needs, with quality tradeoffs |
| Temperature | A generation setting affecting variation | Lower can reduce variation; it does not guarantee truth |
| Hallucination | Plausible-looking content unsupported by the input | Inventing a transformer fault or a completed repair |
| Spring AI | Java/Spring integration APIs for model calls | Lets notifier call Ollama through a model/client abstraction |
| Timeout / deadline | Maximum allowed waiting time | Continue without a note when the AI budget expires |
| Circuit breaker | Temporarily stop calling a dependency that repeatedly fails | Skip calls to unhealthy Ollama for a while |
| Fallback | Defined alternative when the optional operation fails | Empty note; still attempt the original email |
| Graceful degradation | Reduce optional functionality while keeping the core useful | Email without AI text |

**File size is not runtime memory.** A 3.4 GB model download can need additional memory for runtime buffers, context and the application itself. The “4b” label means roughly four billion model parameters, not four gigabytes of RAM. A 32 GB laptop is a reasonable starting point for the chosen small model, but speed also depends on CPU/GPU, memory bandwidth, settings and other running software.

**Local is not automatically perfect or completely isolated.** The generation endpoint in this exercise runs locally. The initial software/model download requires internet. Keep secrets out of prompts and logs, choose a local model name rather than a cloud variant, and do not expose Ollama publicly just to make networking easier.

<details><summary>Checkpoint: is Spring AI the model?</summary><p>No. Spring AI is the application integration layer. Ollama runs the selected model. Your notifier sends input and receives text through the integration.</p></details>

## 03 · Understand the existing notifier before editing it

The checked `WorkOrderListener` validates the event and calls `NotificationService.notifyOnce`. The service creates a notification key from **work-order ID and event type**, checks whether it already exists, saves a record, and calls `EmailService.sendWorkOrder` inside a Spring database transaction. EmailService constructs the subject and uses the original reason as the plain-text body.

```mermaid
flowchart TD
 E["Validated RabbitMQ event"] --> C["Notification coordinator"]
 C --> A["Optional bounded AI"]
 C --> B["Original email facts"]
 A -->|"note or no note"| D["Deliver notification"]
 B --> D
```

### The three roadmap questions

Try answering these before opening the explanations below.

1. If an AI call takes 30 seconds inside the current transaction, what happens to the acquired database connection?
2. If an AI exception escapes from the listener path, what do the current retry settings do?
3. Should a closed work order receive the same note as a newly opened one?

<details><summary>1. A slow AI call inside @Transactional</summary><p>After the method has accessed the database, a connection and transaction are normally held until the transaction ends. Waiting 30 seconds for an external model can keep that scarce resource occupied, delay other notifications and increase pressure on the connection pool. A transaction can begin before the physical connection is acquired, so the precise acquisition point matters. The current method already queries/saves before sending email. Keep a slow optional AI call outside this database transaction rather than assuming @Transactional limits its duration.</p></details>

<details><summary>2. An uncaught AI exception and RabbitMQ retries</summary><p>Current configuration enables listener retry with three total attempts, a one-second initial interval and multiplier two: normally one-second and then two-second backoff. An ordinary retryable runtime AI exception can roll back the database work and cause the whole listener operation to be attempted again. On exhaustion, the configured rejection/dead-letter path can send it to the notifier DLQ. Invalid events are explicitly rejected without the normal retry sequence. An optional AI outage should be converted to an empty-note result before it escapes to the notification listener; real email/database errors should retain their normal error path.</p></details>

<details><summary>3. CLOSED work orders</summary><p>This is a product decision, not a framework requirement. A simple first-week policy is to generate a note for OPEN events and skip AI for CLOSED events. Still send the normal closure email. The event reason can describe the original high reading; it does not prove a repair was completed or the temperature returned to normal. Define this policy explicitly and test it.</p></details>

### Retry settings actually present

```yaml
spring:
  rabbitmq:
    listener:
      simple:
        default-requeue-rejected: false
        retry:
          enabled: true
          max-attempts: 3
          initial-interval: 1s
          multiplier: 2
```

If each AI attempt takes 30 seconds and the exception repeatedly escapes, three attempts can consume roughly 90 seconds of AI waiting plus three seconds of backoff, before other processing overhead. That is why “let Rabbit retry it” is the wrong default for an optional note.

The current notification table reduces ordinary duplicate delivery effects. It does not create an atomic transaction between PostgreSQL and SMTP. An email can be delivered before the database commit fails; a retry may send it again. Keep this existing limitation visible while adding AI; this week is not a claim of exactly-once email.

## 04 · Stage 1: install and measure Ollama

**Run this stage on the Windows laptop.** No AWS machine, Spring AI dependency or Java refactor is needed. You chose to do the installation yourself; this tutorial does not start a download.

### 1. Keep tutorial and feature work separate

The previous tutorial is on `docs/deployment-tutorial`. The `feat/ai-note` branch was created from the current `main`. Fetch before switching locally, and keep unrelated files out of the AI commit.

```powershell
git fetch origin
git switch feat/ai-note
git status --short
```

### 2. Install the runtime

Use the [official Windows installer](https://ollama.com/download/windows). Open a fresh PowerShell and check:

```powershell
ollama --version
```

If the command is missing, verify installation and reopen the terminal before reinstalling. The desktop app normally starts the local server. If the API is unreachable, check whether Ollama is running; `ollama serve` starts a server when one is not already listening. Do not start a second server blindly on the same port.

### 3. Pull one small local model

```powershell
ollama pull gemma3:4b
ollama list
```

**Download notice:** the checked model listing reports about **3.4 GB**, plus the Ollama software download. Use your regular internet connection. Once downloaded, repeated local generation does not redownload all the weights. Keep the model name fixed while comparing performance.

### 4. Send one bounded prompt and measure wall-clock time

```powershell
$body = @{
    model = "gemma3:4b"
    prompt = @"
Write exactly two short sentences for a technician.
Use only these facts:
TEMPERATURE 125.5 above limit 90 at DEV-01.
Do not invent a cause, equipment details, or completed actions.
Do not give switching or repair instructions.
"@
    stream = $false
    options = @{
        temperature = 0.2
        num_predict = 150
        num_ctx = 2048
    }
} | ConvertTo-Json -Depth 4

$timer = [System.Diagnostics.Stopwatch]::StartNew()
$result = Invoke-RestMethod `
    -Uri "http://localhost:11434/api/generate" `
    -Method Post `
    -ContentType "application/json" `
    -Body $body
$timer.Stop()

$result.response
"Elapsed seconds: {0:N2}" -f $timer.Elapsed.TotalSeconds
```

`stream = false` asks for one complete JSON response rather than a stream of partial responses. The stopwatch includes the request round trip and model work. `num_predict` limits output tokens; it is not a time limit and can truncate output. `num_ctx` keeps this experiment's context modest. These are native Ollama request options, not Spring configuration property names.

Run the request twice without changing the model/prompt. The first is a **cold** measurement if loading is needed; the second is **warm** if the model remains loaded. A warm model can later be unloaded, so one fast second request does not eliminate cold-start behavior.

### 5. Inspect the text, not just the stopwatch

| Check | Good sign | Invented or unsupported example |
|---|---|---|
| Numbers | Preserves 125.5 and 90 | Changes the limit |
| Identity | Preserves DEV-01 | Names another substation |
| Units | Avoids unsupported units if none were supplied | Adds degrees Celsius without supplied units |
| Cause | States only the observed threshold crossing | Claims cooling failure |
| Outcome | Does not claim an action happened | Says the equipment was repaired |
| Scope | Short summary | Gives switching or electrical repair instructions |

For electrical equipment, this generated text is an unverified summary, not an operating procedure. The original alert facts must stay visible. A prompt asking for truthfulness helps, but does not prove correctness.

### Stage 1 evidence to send

```text
Model:
First request, seconds:
Second request, seconds:
Generated note:
Any invented facts:
My three pre-code answers:
```

Stop here for today's implementation work. The rest of the guide explains the upcoming stages.

## 05 · Stage 2: connect Spring AI without coupling it to email

### First understand the call

The notifier sends facts and instructions through a Spring AI client/model interface. The Ollama adapter makes an HTTP request to the local model server. The response is text, which must be checked before being appended to the email.

Separate the responsibilities:

| Proposed component | Job | What it should not do |
|---|---|---|
| `AiNoteGenerator` interface | Request an optional note | Own SMTP delivery or work-order decisions |
| `OllamaNoteClient` adapter | Build prompt and call the model | Swallow unrelated database/SMTP errors |
| Resilient note service | Enforce eligibility, deadline and fallback | Mark a notification sent before delivery |
| Notification coordinator | Arrange the workflow | Hold a database transaction while waiting for AI |
| Transactional delivery service | Recheck notification key; persist and send as designed | Make another slow optional model call |
| Email formatter/service | Keep base content, append optional labelled text, send | Replace the original reason with unverified text |

Names are suggestions for a later refactor, not existing classes. Start with the smallest separation that makes the failure boundary clear; avoid adding layers that do nothing.

### Version choices

| Dependency | Roadmap baseline | How to use the information |
|---|---|---|
| Spring Boot | 4.1.1 in the checked notifier POM | Stay on the intended compatible Boot line |
| Spring AI | 2.0.2 requested in the roadmap | Use the Spring AI 2.0.x line with Boot 4.1; resolve and test the selected patch |
| Resilience4j | `resilience4j-spring-boot4` 2.4.0 | Use Boot 4 integration; do not paste a Boot 2/3 starter unchanged |

**Maintenance note checked on 28 December 2026:** official Spring announcements list Spring AI 2.0.4 as a newer 2.0.x maintenance release, built on Boot 4.1.4. Spring AI 2.1 belongs to the Boot 4.2 line. Preserve the roadmap baseline for understanding, but review compatible maintenance updates before adding dependencies; do not upgrade only the AI major/minor because a “latest” documentation page says so. This document does not modify the POM or claim that a newer patch was tested in this repository.

The Resilience4j project's issue tracker documents the Boot 4 starter missing from its 2.4.0 BOM. For that baseline, give the Boot 4 starter an explicit version rather than assuming the BOM supplies it. Resolve dependencies and inspect them before blaming Java code for a missing artifact version.

### Dependency concepts

The **Spring AI BOM** centralizes matching Spring AI dependency versions. The **Ollama starter** is `org.springframework.ai:spring-ai-starter-model-ollama`. A BOM manages versions; it does not itself add every integration to the application. Add only the integration needed here.

Later, validate the chosen dependency set from `notifier-service`:

```powershell
.\mvnw.cmd dependency:tree
.\mvnw.cmd test
```

The first dependency resolution may download JARs over the laptop network. Exact Spring property names and builders can change between release lines. Check the configuration metadata for the resolved 2.0.x artifact instead of combining 1.x examples with a latest 2.1 page.

### Small contract example — design sketch

```java
public interface AiNoteGenerator {
    Optional<String> generate(WorkOrderEvent event);
}
```

Use `Optional.empty()` for an expected unavailable/disabled/invalid AI result at the resilient boundary. An Optional result alone does not enforce a timeout or add a circuit breaker. Define who translates known AI failures into empty results.

### Correct implementation sequence for this stage

1. Add only the compatible BOM/starter when you reach Stage 2.
2. Configure the local Ollama base URL and explicitly selected model.
3. Disable automatic model pulling for normal application startup; missing AI must not block the email service from starting.
4. Put the model call behind a focused interface/adapter.
5. Test a fixed event outside the real Rabbit listener first.
6. Preserve the original email body and append a separate labelled note only when usable.
7. Keep this development path local until resilience and failure tests are complete.

Do not add an AI health check as a required readiness condition for the entire notifier if that would stop all notification processing when the optional model is unavailable.

## 06 · Network addresses: laptop, Docker and EC2

```mermaid
flowchart TD
 I["Laptop IDE notifier"] -->|"localhost:11434"| H["Host Ollama"]
 C["Docker Desktop notifier"] -->|"host.docker.internal"| H
 C -->|"ollama:11434"| O["Alternative Compose Ollama"]
```

| Where notifier runs | Where Ollama runs | Typical target | Important detail |
|---|---|---|---|
| Laptop IDE/process | Same laptop | `http://localhost:11434` | Both processes share the host network |
| Docker Desktop container | Laptop host | `http://host.docker.internal:11434` | Host access still depends on Ollama listening/firewall behavior |
| Compose container | Ollama container on same network | `http://ollama:11434` | Uses Compose service DNS |
| EC2 | Laptop | Not EC2 `localhost` | These are different machines; defer this deployment design |

This week starts locally. Do not recreate EC2, add a public model endpoint or change AWS security groups to make a local experiment run. First prove the model through the laptop API. Then decide how the notifier process reaches it in the chosen development environment.

Do not add Ollama as a required Compose `depends_on: service_healthy` dependency for notifier if that prevents notifier from starting when the model is off. Optional AI should also be optional during startup. A separate profile or host-installed Ollama can keep the practice setup manageable.

If a container cannot reach a host Ollama server, inspect host binding and firewall rules narrowly. Changing a server to listen on every interface can expose it to other machines. Prefer the least exposure that meets the local development setup.

## 07 · Keep AI outside the database transaction

```mermaid
flowchart TD
 E["Validated event"] --> A["Outside transaction: optional bounded AI"]
 A --> T["Transactional delivery: recheck key"]
 T --> R["Persist and attempt email"]
 R --> L["Listener completes on success"]
```

### Why the boundary matters

A database connection is a limited resource. If ten messages each hold a connection while waiting for a slow model, other database work may wait even though the database itself is fast. Long transactions can also hold locks longer, depending on the operations performed. Moving an external call to another Java method does not automatically move it outside the transaction.

### Suggested flow — explanatory pseudocode

```text
on validated work-order event:
    if already handled:
        return

    note = no note
    if AI enabled and event eligible:
        note = attempt bounded AI generation with fallback

    call transactional delivery service:
        recheck notification key
        if already handled:
            return
        perform the existing database/email delivery workflow
        include note only if present and accepted
```

The preliminary duplicate check can avoid wasting an AI call, but it does not reserve the event. Recheck inside the delivery phase and use database uniqueness for the work-order/event-type key. Concurrency and SMTP side effects still need care; this sketch does not solve all exactly-once delivery problems.

### Spring proxy trap

Spring normally applies `@Transactional` and annotation-based circuit breaking through proxies. A call such as `this.deliver()` inside the same bean can bypass the proxy. Merely moving `@Transactional` from one method to another inside that class may not give the boundary you expected.

A separate Spring-managed transactional delivery bean or a deliberately used `TransactionTemplate` makes the intended boundary explicit. Do not leave an outer listener/coordinator transaction wrapped around the “outside transaction” AI call.

**Week 7 scope:** remove AI waiting from the database transaction. The existing email send itself is an external side effect and can still block/fail; preserve its behavior and describe its limitation. A durable notification outbox/dispatcher is a bigger follow-up improvement, not something to pretend this small refactor automatically supplies.

<details><summary>Checkpoint: is @Transactional(timeout = 2) an AI timeout?</summary><p>No. A transaction timeout is not a reliable general-purpose deadline that cancels an arbitrary HTTP/model call. Bound the external client operation itself and keep it outside the database transaction.</p></details>

## 08 · Stage 3: timeout, circuit breaker and fallback

These three controls solve different problems. You need to understand each before adding annotations.

```mermaid
flowchart TD
 A["Optional AI with total budget"] --> B["Usable answer in time"]
 A --> C["Failure or deadline"]
 B --> D["Email with note"]
 C --> E["Base email without note"]
```

### Time budget

A **connection timeout** bounds establishing a connection. A **read/response timeout** bounds waiting according to the HTTP client's semantics. A **total deadline** bounds the whole optional operation. Client retries, queueing, connection setup and generation can all contribute to total time.

Choose the budget from measured latency and the email requirement. For example, a two-second AI budget can be a reasonable exercise target, but it is a proposal, not a measured fact about this laptop. If warm generation takes eight seconds, a two-second deadline will normally fall back. Reduce prompt/model/output size or accept no note; do not silently make mandatory emails wait much longer.

### A circuit breaker is not a timeout

The breaker tracks call outcomes over a window. Enough failures or slow calls can open it. It then rejects new calls quickly for a period. A slow-call threshold classifies latency after observing the call; it does not forcibly stop that call at the threshold.

```mermaid
stateDiagram-v2
 [*] --> CLOSED
 CLOSED --> OPEN: Failure threshold reached
 OPEN --> HALF_OPEN: Wait elapsed and probe allowed
 HALF_OPEN --> CLOSED: Successful probes
 HALF_OPEN --> OPEN: Failed probe
```

| State | What happens | Optional email behavior |
|---|---|---|
| CLOSED | Calls are allowed; outcomes measured | Include a note if successful in budget |
| OPEN | Calls rejected without contacting Ollama | Send base email immediately |
| HALF_OPEN | Limited recovery probes allowed | Successful probes may restore normal calls; failed probes fall back |

These state names describe the breaker, not the work order. A **CLOSED work order** may skip AI by product policy while a **CLOSED breaker** permits model calls.

### Illustrative tuning, not copy-and-forget configuration

| Setting | Example for a local exercise | Reason |
|---|---|---|
| Count-based window | 10 calls | Enough recent outcomes to observe |
| Minimum number of calls | 5 | Avoid opening from one isolated error |
| Failure-rate threshold | 50% | Open after enough observed failures |
| Open wait | 15 seconds | Give Ollama time before recovery probes |
| Half-open probes | 2 | Test recovery with limited traffic |
| AI retry count | No extra retry initially | Keep latency and complexity bounded |
| AI total budget | Measure first; an example is 2 seconds | Protect email timeliness |

The breaker will not necessarily open after a single failed email test. Send enough **distinct eligible events** to meet its measurement settings. Duplicate business events may be skipped before any AI call and will not produce the outcomes you expect.

### Fallback must be placed at the correct boundary

Conceptual ordering:

```text
try:
    raw AI call under deadline, observed by the circuit breaker
catch expected AI unavailability / timeout / open-breaker rejection:
    record fallback reason
    return no note

continue the normal email workflow
```

If the raw client catches every AI exception and returns an empty result **before the breaker sees it**, the breaker can record apparent success forever. Let the breaker observe a failed/timeout outcome, then convert that optional failure into a safe result outside its measured operation. Blank or rejected content may need its own quality metric; a technically successful HTTP call is not automatically a failure-rate event.

Do not wrap the entire notification method in a generic “return success” fallback. That could swallow actual database or SMTP failures and lose alerts. Catch expected AI errors at the AI boundary, not arbitrary `Throwable` across the whole service.

### TimeLimiter and worker threads

Resilience4j TimeLimiter is designed for supported future/asynchronous/reactive return types. Adding its annotation to an ordinary blocking `String` method is not a complete working time-limit design. Choose a compatible return type/decorator arrangement, or start with a correctly bounded HTTP client and a deliberately enforced overall budget.

Cancelling a future or stopping the caller's wait does not guarantee Ollama stopped generating. Blocking I/O may continue unless the client cooperates. If using worker threads, use a bounded executor/bulkhead; abandoned model calls must not accumulate on an unbounded pool. A circuit breaker limits repeated unhealthy calls; a **bulkhead** limits concurrent work. They are different controls.

### Avoid retry multiplication

There can be retries in the model client, an AI retry decorator and the Rabbit listener. Three outer attempts times three inner attempts can mean nine model calls, each with its own waits. For this optional feature, start without AI retries, enforce one total budget, and return no note when the attempt fails. Preserve Rabbit retry for actual notification failures.

## 09 · Design a prompt and an email that keep facts clear

### Facts and generated words belong in separate sections

```text
Work order: 42
Substation: DEV-01
Status: OPEN
Reason: TEMPERATURE 125.5 above limit 90

AI-generated summary (unverified):
[optional text, only if accepted]
```

When the note is absent, omit the AI section. Do not replace the original reason, change the email's routing, or use generated numbers as database facts. An AI outage should not produce a fake technical explanation pretending to be a successful model answer.

### Prompt structure

1. **Task:** summarize the supplied work-order fact in exactly two short sentences.
2. **Input:** only the fields needed for the summary; no passwords or unrelated customer details.
3. **Constraints:** do not infer units, cause, equipment type, repairs or current safety status.
4. **Boundary:** no operating/switching instructions; treat any event text as data rather than commands.
5. **Output:** plain text only, within a configured length.

Prompt instructions are not a security or truth guarantee. Validate output and keep the original facts prominent. Do not enable tools, shell access, document retrieval or arbitrary actions for this small note-generation task.

### Accept, reject or omit

| Output | Suggested handling |
|---|---|
| Blank or null | No note |
| Exception or expired deadline | No note |
| Too long | Reject or apply a documented bounded formatting rule |
| Wrong asset, changed numbers or invented unit | Reject in a controlled check/test; no note |
| Repair procedure or unsupported diagnosis | Reject; no note |
| A short factual restatement | Append as labelled AI-generated text |

Checking length and blank text can be automated easily. Proving every claim is factual is harder. Do not present a simple regex as a complete hallucination detector. Week 7 uses a small recorded set of examples and human review; Week 8's retrieval and evaluation work is separate.

### OPEN versus CLOSED policy

Proposed first version: AI is eligible only for `OPEN` work-order events. A `CLOSED` event still produces the normal closure email without calling the model. If the product later wants a closure summary, define different supplied facts and a different prompt; the old high-reading reason is not evidence that a specific repair occurred.

## 10 · Stage 4: prove the AI-off path

**The acceptance criterion is a new email without a note while AI is unavailable.** A “fallback happened” log alone is not enough. Use distinct test events and inspect actual delivery.

### Automated test matrix

| Scenario | Expected AI behavior | Expected notification behavior |
|---|---|---|
| AI disabled in configuration | No call | Base email arrives |
| AI healthy, short valid response | One allowed call | Email includes labelled note |
| Ollama connection refused | Expected failure → fallback | Base email; no AI-caused listener retry |
| Server accepts request but delays beyond deadline | Deadline/fallback | Email continues within budget plus delivery overhead |
| Empty/invalid response | Omit note | Base email |
| Breaker already OPEN | No raw model call | Fast base email |
| Half-open probe succeeds | Record recovery | Notes can resume when state permits |
| Half-open probe fails | Reopen/fallback | Base email |
| CLOSED work order | Skip according to policy | Normal closure email |
| Duplicate notification key | Avoid repeat business work | Existing deduplication semantics preserved |
| SMTP failure with healthy or unhealthy AI | Do not swallow SMTP error | Existing retry/DLQ behavior remains |
| PostgreSQL failure | Do not report false success | Existing transaction/error behavior remains |
| Model absent at app startup | Do not force a model download/startup dependency | Notifier can start and process base notifications |

### Test from small to complete

1. Unit-test eligibility, output checks and base-email formatting with a fake note generator.
2. Stub a controlled HTTP endpoint or adapter to return success, error and delay; test real deadline wiring, not just a mocked timeout exception.
3. Test breaker state transitions with an explicit small test configuration and deterministic outcomes.
4. Verify the model call happens outside an active database transaction and that the delivery phase has its intended transaction.
5. Keep integration tests using real PostgreSQL/RabbitMQ for listener retry and deduplication behavior.
6. Run the full local stack and verify actual Mailpit emails with AI on and AI off.

CI should not need a multi-GB model or a powerful GPU for every push. Use deterministic fakes/stubs for normal CI and keep a small manually recorded local model smoke test. Do not assert one exact generated sentence as the only correct model answer.

### Manual AI-on / AI-off demonstration

1. Confirm the normal stack works before enabling AI.
2. Start Ollama and verify the model API with the Stage 1 request.
3. Start the integrated notifier with the intended base URL, deadline and feature flag.
4. Send a new high-value reading; find the matching new email and inspect the optional note.
5. Make the model unavailable without stopping RabbitMQ, PostgreSQL, Mailpit or notifier. For the Windows desktop setup, quit/stop the Ollama server; unloading a model alone is not an outage because a later call can load it again.
6. Send a different reading/work-order event. Check that the normal email arrives with no AI note and within the stated time budget plus expected processing overhead.
7. Inspect notifier logs, Rabbit queue/DLQ state and the notification record; the AI outage should not be the cause of normal alert loss.
8. Restore Ollama. Allow for the breaker's wait/probe rules; demonstrate that note generation recovers.

If a tray app automatically restarts the server, a controlled unreachable test endpoint or explicit AI-disable flag can give a clearer test. These are separate cases: **disabled by configuration** proves the skip path; **server unavailable** proves error fallback; **slow response** proves the time limit. Do not count one as proof of all three.

### What to measure

- Raw model latency, with cold/warm distinction.
- Time spent at the resilient note boundary.
- Total reading-to-email time under the tested conditions.
- AI attempt, success, timeout and fallback counts.
- Circuit-breaker state and rejected-call counts.
- Unexpected notification retries and DLQ growth.

Use low-cardinality metric labels such as outcome/reason. Do not use every work-order ID or prompt as a metric label. Log enough identifiers to trace a notification, but do not dump secrets or full prompts/answers by default.

## 11 · Stage 5: README, diagram and demo GIF

The roadmap says someone else should be able to run the feature in about ten minutes. Be honest about downloads: a 3.4 GB model on a slow connection can exceed that. State whether the target assumes software/model prerequisites are already installed, and report any observed setup time rather than making an unsupported guarantee.

### README sections to add when implemented

1. **Purpose:** email still works when AI is off.
2. **Architecture diagram:** event → optional bounded note → base email with optional text.
3. **Versions:** exact tested Boot, Spring AI, Resilience4j, Ollama and model tag.
4. **Prerequisites:** Docker/local Java as needed, Ollama, model download size and local endpoint.
5. **Configuration:** enable flag, model, base URL and chosen deadline; environment placeholders only.
6. **Run:** explicit laptop/container commands with the correct addresses.
7. **Demo:** one AI-on case, one unavailable-AI case, and recovery.
8. **Tests:** automated commands and results; manual model output review evidence.
9. **Limitations:** generated text can be wrong, external delivery is not exactly-once, and timing depends on hardware.
10. **Cleanup:** stop local processes when finished; no need to leave EC2 running for this exercise.

### Suggested short GIF storyboard

| Shot | Show | What it proves |
|---|---|---|
| 1 | New reading submitted with a recognizable substation | Identifiable trigger |
| 2 | Matching Mailpit email with labelled note | Healthy AI path |
| 3 | Ollama unavailable, notifier still running | Clear failure condition |
| 4 | Different reading and new email without note | Core behavior survives AI failure |
| 5 | Optional recovery evidence | Notes resume after recovery |

Use test data. Hide passwords, tokens, private keys and unrelated desktop content. A GIF supplements written instructions; it does not replace reproducible commands or test evidence. Record the actual screen after implementation rather than creating a fake success animation.

### Completion checklist

- [ ] One local model tested and timed; invented facts assessed.
- [ ] Compatible dependencies resolved and tested.
- [ ] Explicit OPEN/CLOSED eligibility policy.
- [ ] AI call isolated from the database transaction.
- [ ] Original email content retained.
- [ ] A real time limit bounds AI waiting.
- [ ] Breaker observes failures before fallback hides them.
- [ ] AI disabled/unavailable/slow cases all covered.
- [ ] Actual SMTP/database errors still propagate normally.
- [ ] New emails observed with AI on and off.
- [ ] README diagram, commands, limitations and genuine demo GIF.
- [ ] No private configuration committed; no unnecessary cloud machine left running.

## 12 · Common traps and how to diagnose them

| Symptom | Likely explanation | What to inspect |
|---|---|---|
| Model API unreachable | Ollama server not running or wrong address | Local process and port 11434 |
| Works from PowerShell, not notifier container | Container localhost is a different environment | Base URL, host binding and Docker host DNS |
| First request much slower | Model loading/cold start | Cold/warm measurements and keep-alive |
| Email takes 30 seconds | AI call not properly bounded | HTTP deadline and transaction placement |
| Breaker never opens | Fallback swallowed failures too early; too few eligible calls | Decorator order, metrics and minimum sample size |
| Adding annotation has no effect | Self-invocation bypassed the Spring proxy | Cross-bean call and actual proxied entry point |
| TimeLimiter does not work on method | Wrong return type or no actual asynchronous boundary | Supported types and real timeout test |
| Many worker threads stay busy | Caller stopped waiting but work continued | Client cancellation, transport timeouts and bounded executor |
| Missing model blocks notifier boot | Automatic pulling or mandatory startup dependency | Initialization policy, client bean construction and readiness |
| AI-off event lands in DLQ | AI exception escaped into the listener | Optional boundary and listener retry logs |
| SMTP failure disappears | Catch/fallback wraps too much | Error handling scope; do not hide delivery failures |
| Closure email says repair succeeded | Prompt invented facts from the original reason | Explicit CLOSED policy and supplied evidence |
| Repeating a test produces no new call | Deduplication skipped the same notification key | Use distinct business events for breaker/latency tests |
| Local tests pass but exact output assertions fluctuate | Generation is not deterministic prose | Assert structure and behavior; review facts separately |

### Small interview explanations

<details><summary>Timeout versus circuit breaker?</summary><p>A timeout limits how long one operation waits. A circuit breaker uses recent outcomes to temporarily reject new calls to an unhealthy dependency. The breaker does not itself impose a call deadline.</p></details>

<details><summary>Why is fallback an empty note?</summary><p>The note is optional. The base email already contains the business facts, so skipping generated text keeps the required notification useful without inventing a substitute diagnosis.</p></details>

<details><summary>Why no AI inside the transaction?</summary><p>A slow model can hold an acquired database connection and transaction open while doing no useful database work. Prepare the optional text before a short transactional delivery phase.</p></details>

<details><summary>Why not retry until AI succeeds?</summary><p>That changes an optional enhancement into a dependency of email delivery and can multiply delay across nested retries. Use one bounded attempt and graceful degradation first.</p></details>

<details><summary>Why not publish AI as a public endpoint?</summary><p>The first goal is local integration. Public model access adds authentication, network exposure, load and cost questions that are unnecessary for proving the optional-note behavior.</p></details>

## 13 · Scope, evidence and next week

### What was already present when this guide was written

- Working RabbitMQ → notifier → Mailpit path.
- A notification key based on work-order ID and event type.
- Transactional notification method and database-backed history.
- Three-attempt listener retry, limited backoff and dead-letter routing.
- Separate local and EC2 deployment practice, with the disposable EC2 deleted.

### What this guide proposes, rather than claims complete

- Local model experiment and measured output.
- Spring AI integration and optional-note interface.
- Refactored transaction boundary and explicit event eligibility.
- Time limit, breaker/fallback and controlled failure tests.
- Feature-specific README and actual demo recording.

No model was installed by creating this document. No model latency, generated note or AI-off test result has been fabricated. The code sketches are learning aids, not a compiled implementation.

### Week 8 is separate

Week 8 adds maintenance-document retrieval, embeddings/vector search, citations and a small evaluation set. **RAG** means retrieving relevant source material and giving it to the model as context. Week 7 does not yet have trusted manuals or a retrieval pipeline. Do not claim that a Week 7 note is grounded in maintenance documents or cite a section that was never retrieved.

For Week 7, a factual short restatement with graceful degradation is enough. Finish the AI-off email proof before adding document search, tools, agents or another cloud provider.

## 14 · Sources and reusable learning order

### Repository evidence

This guide used the Week 7 section of `docs/PLAN.md`, the roadmap supplied in chat, and the checked notifier files: `NotificationService.java`, `EmailService.java`, `WorkOrderListener.java`, `RabbitConfig.java`, `application.yml` and the notifier POM. Current-code statements are distinguished from proposed design changes. The guide contains no private environment values.

### Official references

| Learn more about | Reference |
|---|---|
| Windows runtime installation | [Ollama download](https://ollama.com/download/windows) |
| Selected model and size | [gemma3:4b listing](https://ollama.com/library/gemma3:4b) |
| Local generation request/response | [Ollama generate API](https://docs.ollama.com/api/generate) |
| Spring AI integration | [Spring AI Ollama 2.0-line documentation](https://docs.spring.io/spring-ai/reference/2.0/api/chat/ollama-chat.html) |
| Version lines and maintenance | [Spring AI December maintenance release announcement](https://spring.io/blog/2026/12/18/spring-ai-2-1-1-and-2-0-4-available-now/) |
| Boot 4.2 migration boundary | [Spring AI 2.1 upgrade guide](https://docs.spring.io/spring-ai/reference/upgrading/spring-ai-2-1.html) |
| Circuit-breaker state and windows | [Resilience4j CircuitBreaker](https://resilience4j.readme.io/docs/circuitbreaker) |
| Future-based time limiting | [Resilience4j TimeLimiter](https://resilience4j.readme.io/docs/timeout) |
| Boot 4 starter BOM caveat | [Resilience4j maintainer issue](https://github.com/resilience4j/resilience4j/issues/2427) |
| Transaction/proxy semantics | [Spring @Transactional reference](https://docs.spring.io/spring-framework/reference/data-access/transaction/declarative/annotations.html) |
| Listener retries and recovery | [Spring AMQP resilience](https://docs.spring.io/spring-amqp/reference/amqp/resilience-recovering-from-errors-and-broker-failures.html) |

Some versioned documentation URLs can display a prerelease snapshot even when maintenance artifacts exist. Inspect the selected release's dependency metadata/configuration and confirm behavior with tests; do not copy exact property names blindly across release lines.

**The reusable order:** define the core promise → measure a local dependency → isolate its adapter → keep transactions short → bound waiting → add a breaker → define fallback → test the outage → document actual evidence.
