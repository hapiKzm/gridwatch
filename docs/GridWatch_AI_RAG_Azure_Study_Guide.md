# AI, RAG, Evaluation and Azure: Your Study Guide


## 01 · Your source, your roadmap

This tutorial expands **`docs/ai-azure-tutorial.md`** from your GridWatch repository. It follows that file's learning order: **Week 7 → Week 8 → Azure extra**. It keeps the original teaching approach: use a small **library application** to learn the APIs, then write the GridWatch version yourself.

The six subject diagrams come from the source file's linked SVGs. They are embedded here, so the visual guide can be read offline without downloading images. The roadmap illustration is added for navigation. The source file has been read, not overwritten.

| Part | Source estimate | Main promise | Evidence |
|---|---|---|---|
| Week 7 | 10 hours | AI can add a note; AI failure must not block email | Email with a note, then a new email without one when AI is off |
| Week 8 | 13 hours | Notes use supplied public manuals and are evaluated | Retrieved sections, checked citations, 20-case report |
| Azure extra | 4 hours | A small cloud demo works, then resources are removed | One end-to-end alert and verified cleanup |

These are planning estimates, not measured completion times. Model downloads, debugging, cloud eligibility and stateful infrastructure can make the work longer. Do one session at a time; do not install everything first.

**How to read:** plain-language explanation → diagram → generic example → exercise → clear finish condition. Expand checkpoint answers only after trying them. Code snippets teach the parts; they are not a complete ready-to-run GridWatch implementation.

The first implementation sequence is Week 7; complete it before starting retrieval and cloud deployment:

```mermaid
flowchart TD
 A["1. Ollama and measurement"] --> B["2. Spring AI adapter"]
 B --> C["3. Deadline, breaker, fallback"]
 C --> D["4. AI-off tests"]
 D --> E["5. README and demo"]
```

## 02 · The 13-session study plan

| Session | Learn | Do | Stop when |
|---|---|---|---|
| 1 | LLM, token and hallucination | Explain both terms out loud | You can explain without copying definitions |
| 2 | Prompting and Ollama | Test a short prompt five times | You have recorded whether all five obey the rules |
| 3 | Calling from Java | Run library Example A in a separate project | A book tip appears in the console |
| 4 | Transactions and slow calls | Read `notifyOnce`; draw its transaction boundary | You can explain where optional AI should happen |
| 5 | Timeouts and circuit breakers | Run library Example B with AI unavailable and slow | You observe timeout and breaker behavior separately |
| 6 | Week 7 integration | Implement your own GridWatch adapter and fallback | A fresh email arrives with AI off |
| 7 | Embeddings and similarity | Run Example C, predict changed inputs | You understand why the scores change |
| 8 | pgvector | Insert three toy vectors; query nearest neighbor | SQL returns the expected section |
| 9 | RAG | Load one allowed manual and retrieve a section | A relevant query finds the intended evidence |
| 10 | Evaluation Python | Run Example D; add a fifth case | You predict both percentages before running |
| 11 | Evaluation design | Freeze 20 cases and run a repeatable report | You can separate retrieval, citation and abstention errors |
| 12 | Container Apps basics | Budget first, deploy a sample, then clean it up | Public URL works and sample resources are removed |
| 13 | Stateful application deployment | Choose dependencies; run a GridWatch demo | One alert works; the demo resource group is deleted |

The source links optional videos by 3Blue1Brown and Andrej Karpathy. They can support Session 1, but you do not need to understand attention mathematics to add this optional note safely. Focus first on the system behavior.

**Download planning:** Ollama software, model weights, new Maven dependencies, a pgvector-capable image and Azure container images can all use network data. None of those downloads are started by this guide. A separate embedding model can require another download in Week 8.

## 03 · Week 7: what a language model actually does

An LLM generates a sequence of text pieces by predicting plausible next pieces from its context. This is different from querying an authoritative database. It may recall information from training, but it does not automatically verify that information against a live source.

A **token** can be a word, part of a word, punctuation or another encoded text unit. A **prompt** supplies instructions and input. A **system prompt** usually holds stable rules; the user message supplies this request's facts. The **context window** limits the amount of input/output history the model can handle in one interaction.

**Hallucination** means the model produces an unsupported or false claim that can sound convincing. For GridWatch, examples include inventing an equipment fault, changing a limit, adding an unsupplied unit, or claiming a repair was completed. Low **temperature** can make output less varied, but does not prove its truth.

| Choice | Local model through Ollama | Hosted model API |
|---|---|---|
| Where generation runs | Your selected local machine | Provider infrastructure |
| Setup | Runtime plus model download | Account/API access and network |
| Cost | Hardware/electricity/storage; no per-token model-provider fee for this local run | Depends on provider/plan/token or other usage pricing |
| Speed | Hardware, model size and settings matter | Provider, model, load and network matter |
| Data handling | Local for the local endpoint you actually use | Sent to provider under its terms/configuration |
| Quality | Depends on model/task/prompt | Also depends on model/task/prompt |

The source's “usually faster/better” comparison is a rough intuition, not a guarantee. A local model can be suitable for a short factual summary. Start with Ollama; a paid API is not required for this exercise.

### Session 2: prompt before Java

Install Ollama from the official Windows page, then check `ollama --version`. The selected model, `gemma3:4b`, is listed at about **3.4 GB**. Download only on a connection you intend to use for that amount of data:

```powershell
ollama pull gemma3:4b
ollama run gemma3:4b --verbose
```

Try this instruction as text inside the model session:

```text
Write at most two short sentences for a technician.
Use only this fact: TEMPERATURE 125.5 above limit 90 at DEV-01.
Do not invent a cause, equipment type, units, or completed actions.
Do not give operating, switching, or repair instructions.
No greeting. If the facts are insufficient, say so.
```

Record five outputs, rule violations and timing. “Passed five of five” is a small observed check, not a reliability guarantee. If it fails, simplify the task, revise the prompt and record a new experiment rather than erasing the earlier result.

**Time cold and warm runs separately.** The first call may include model loading; a warm run may be faster. A 4-billion-parameter model is not a promise of 4 GB RAM use. Memory and latency depend on quantization, context and runtime overhead too.

<details><summary>Checkpoint: why can the text sound confident and still be wrong?</summary><p>Fluent next-token prediction is not factual verification. The model can produce a plausible explanation even when its input contains no evidence for that explanation.</p></details>

## 04 · Example A: learn Spring AI with a library app

The source uses a **book-tip application** so you can learn the client without copying a finished GridWatch feature. A title and page count go in; one short sentence comes out. No database or RabbitMQ is needed for this isolated experiment.

### Version baseline and project setup

The source reports Example A tested with Boot **4.1.1**, Spring AI **2.0.2**, and `gemma3:4b`. Those are source-reported results, not tests rerun while creating this guide. A newer 2.0.x maintenance line exists; review compatible patches before integrating, rather than automatically taking Spring AI 2.1, which belongs with Boot 4.2.

Create a separate empty Spring Boot project with a supported JDK. A Java 21 JDK is a practical choice for this lab. Do not mix package names from one project and source files from another. The main application class must component-scan the `demo` package used below.

Add the **BOM** inside dependency management, and the starter inside normal dependencies:

```xml
<dependencyManagement>
  <dependencies>
    <dependency>
      <groupId>org.springframework.ai</groupId>
      <artifactId>spring-ai-bom</artifactId>
      <version>2.0.2</version>
      <type>pom</type>
      <scope>import</scope>
    </dependency>
  </dependencies>
</dependencyManagement>

<dependencies>
  <dependency>
    <groupId>org.springframework.ai</groupId>
    <artifactId>spring-ai-starter-model-ollama</artifactId>
  </dependency>
</dependencies>
```

These are fragments to merge into the proper positions in a valid POM, not a complete POM. Maven dependency resolution can download JARs. The BOM coordinates versions; it does not itself add the Ollama client dependency.

The source's 2.0.2 configuration example is:

```yaml
spring:
  ai:
    ollama:
      base-url: http://localhost:11434
      chat:
        model: gemma3:4b
        temperature: 0.2
```

Property layouts change across versions; older examples put some settings under `chat.options`. Use the metadata/reference matching your resolved artifact. Pull the model explicitly for the lab and avoid startup-time model downloads in a notifier that must run without AI.

### BookTipClient.java

```java
package demo;

import java.util.Optional;
import org.springframework.ai.chat.client.ChatClient;
import org.springframework.stereotype.Component;

@Component
public class BookTipClient {
    private final ChatClient client;

    public BookTipClient(ChatClient.Builder builder) {
        this.client = builder
            .defaultSystem("You help library visitors. Use only supplied facts. "
                + "At most one sentence; do not invent a plot or author.")
            .build();
    }

    public Optional<String> tipFor(String title, int pages) {
        String text = client.prompt()
            .user(u -> u.text("Title: {title}. Pages: {pages}.")
                .param("title", title)
                .param("pages", pages))
            .call()
            .content();
        return Optional.ofNullable(text)
            .map(String::trim)
            .filter(s -> !s.isEmpty());
    }
}
```

The source's sample output was a factual one-sentence restatement of the supplied title/page count. Your generated wording may differ. The added trim/blank check here explains an ordinary empty-result case; it is not a complete hallucination detector.

To see console output, a Spring-created bean must call the client. A simple lab runner bean is enough:

```java
@Bean
CommandLineRunner demo(BookTipClient client) {
    return args -> System.out.println(
        client.tipFor("Dune", 612).orElse("No tip"));
}
```

Use the Spring Boot `CommandLineRunner` and Spring `Bean` imports in a configuration/application class. Calling the client this way goes through the managed bean. Later, with the circuit breaker, keep callers outside the client's own class.

### Read the call line by line

1. `defaultSystem` defines stable instructions.
2. The user template defines this request's facts.
3. `param` substitutes values instead of manually concatenating the message.
4. `call()` performs a blocking model call; it can wait or throw.
5. `content()` extracts text.
6. `Optional` makes absence explicit, but does not catch errors or impose a deadline.

No conversation memory advisor is added here, so the client does not automatically replay the previous book's conversation. Template substitution is not a security sandbox: text values can still contain hostile instructions. Keep input bounded and treat it as data.

**Exercise:** remove the “only supplied facts” rule, run several examples, and compare. Then put the rule back. Do not conclude that one good output means hallucinations are impossible.

## 05 · Translate the idea to GridWatch, not the finished code

```mermaid
flowchart TD
 E["Work-order event"] --> N["Notification workflow"]
 N --> A["Bounded optional AI"]
 A -->|"usable note"| M["Email with note"]
 A -->|"failure or disabled"| B["Base email"]
```

The required result is the work-order email. The generated note is an enhancement. **Graceful degradation** means the system remains useful with less optional functionality when a dependency fails.

### Your design questions

1. A slow model call happens inside `notifyOnce`, which has `@Transactional`. What happens to an already acquired database connection?
2. An AI exception escapes to the Rabbit listener. How many whole listener attempts can occur?
3. Should `OPEN` and `CLOSED` events receive the same kind of generated text?
4. A delivery is repeated. Can the optional AI call run twice even if you later skip the duplicate email?

<details><summary>Hints and answer direction</summary><p>Keep optional AI waiting outside the database transaction. A failure that escapes into the listener can trigger the configured three total attempts, with one- and two-second backoff. Begin with a documented policy such as AI for OPEN only and normal closure email for CLOSED; do not invent a repair from the original reason. Deduplication checks need database uniqueness and a recheck at delivery; an outside-transaction preliminary check does not reserve the event, so duplicate/concurrent messages can still cause extra model calls.</p></details>

### Correct implementation flow

1. Prove the generic model call in isolation.
2. Define a GridWatch interface: work-order facts in, optional validated note out.
3. Place AI work outside the database transaction; use an explicit proxied delivery bean or deliberately managed transaction boundary.
4. Keep base email text deterministic and preserve the original event reason.
5. Bound the AI call, add circuit breaking, then handle expected AI failure as no note.
6. Count note outcomes with Micrometer using low-cardinality labels such as success/timeout/disabled.
7. Test a new email with AI on, off, slow and recovered.

Moving the AI call to a private helper method is not enough if an outer transaction still surrounds it. Spring proxy annotations can also be bypassed by same-class calls. Avoid keeping a database connection occupied during a long model request.

The existing notifier's PostgreSQL transaction does not atomically include SMTP. This new optional feature must not be presented as fixing all duplicate-email crash windows. A notification outbox/dispatcher is a separate reliability improvement.

## 06 · Example B: timeout, retry, circuit breaker and fallback

```mermaid
stateDiagram-v2
 [*] --> CLOSED
 CLOSED --> OPEN: Failure threshold
 OPEN --> HALF_OPEN: Wait and probe
 HALF_OPEN --> CLOSED: Success
 HALF_OPEN --> OPEN: Failure
```

| Tool | Question answered | What it does not do |
|---|---|---|
| Timeout/deadline | How long may this attempt wait? | It does not automatically limit future attempts |
| Retry | Should this transient failure get another attempt? | It can increase total delay and load |
| Circuit breaker | Should new calls be allowed right now? | It does not stop an individual slow call by itself |
| Fallback | What happens when the optional operation fails? | It must not hide real email/database errors |

**CLOSED** means normal permitted calls. **OPEN** means reject calls quickly. **HALF_OPEN** permits limited recovery probes. These names describe the breaker, not the work-order status.

A breaker observes a sliding window of outcomes, but waits for a minimum sample count before deciding. The source notes core defaults of a 100-call window/minimum. A small demo should choose a smaller explicit configuration instead of expecting one failed call to open it. Verify defaults for the installed release rather than relying on a number remembered from another tutorial.

### Source's Boot 4 dependency fragments

```xml
<dependency>
  <groupId>io.github.resilience4j</groupId>
  <artifactId>resilience4j-spring-boot4</artifactId>
  <version>2.4.0</version>
</dependency>
<dependency>
  <groupId>org.springframework.boot</groupId>
  <artifactId>spring-boot-starter-aspectj</artifactId>
</dependency>
```

Keep the explicit Resilience4j version for this baseline; its project tracker documents a Boot 4 starter BOM omission. Ensure the application's chosen AOP integration is actually present and that the caller uses the managed proxy.

### Source configuration, with an important verification rule

```yaml
spring:
  ai:
    retry:
      max-attempts: 0
  http:
    clients:
      connect-timeout: 2s
      read-timeout: 10s

resilience4j:
  circuitbreaker:
    instances:
      bookAi:
        sliding-window-size: 4
        minimum-number-of-calls: 4
        failure-rate-threshold: 50
        wait-duration-in-open-state: 5s
        permitted-number-of-calls-in-half-open-state: 1
```

The original file reports that, in its tested setup, `spring.ai.retry.max-attempts: 0` disabled extra model attempts, whereas `1` allowed one extra try. **Do not generalize those semantics to every Spring retry API or release.** Bind the configuration against the actual installed version and verify with a delayed endpoint. This guide preserves the source's example and reported observation; it has not rerun that experiment.

The source reported roughly 11 seconds for a never-answering server with the zero setting, and about 23 seconds with one extra try under a 10-second read timeout. Those are source-reported timings, not predictions for your machine. Connection refused can fail quickly and therefore does not prove a read timeout works.

`spring.http.clients` can affect other auto-configured clients too. Ensure the actual Ollama transport uses these settings. A read timeout is not necessarily a strict total wall-clock deadline, especially with retries or a streaming response. Measure the complete boundary and enforce the overall budget where the email requirement needs it.

### Annotation and fallback — additions to the library client

```java
private static final org.slf4j.Logger log =
    org.slf4j.LoggerFactory.getLogger(BookTipClient.class);

@io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker(
    name = "bookAi", fallbackMethod = "noTip")
public Optional<String> tipFor(String title, int pages) {
    // Keep the model call from Example A here.
}

private Optional<String> noTip(String title, int pages, Throwable error) {
    log.warn("AI tip unavailable: {}", error.getClass().getSimpleName());
    return Optional.empty();
}
```

This is a method-edit sketch, not a second complete class. The fallback's normal parameters match the original method, with an error parameter added, and its return type matches. The broad error parameter demonstrates fallback dispatch around the model-only method; production handling should distinguish expected optional AI failures from programming faults. Do not wrap SMTP/database delivery in this generic fallback.

Let the breaker observe a failed raw AI call before fallback converts the optional result to empty. If you swallow all exceptions inside the raw model call first, the breaker may only see successful returns.

### Test correctly

1. Call through the Spring bean with Ollama off; inspect results and breaker state.
2. Use enough distinct calls to satisfy the four-call minimum in this example.
3. After the failure threshold, verify raw model calls stop and open-breaker rejections occur.
4. Start Ollama; allow the wait/probe rules; verify recovery.
5. Separately test a server that accepts but delays responses beyond the deadline.

A Resilience4j TimeLimiter needs a supported future/asynchronous/reactive arrangement; putting it on a plain blocking string method is not a complete time-limit design. Cancelling a caller's wait does not guarantee the model server stopped generating. If worker threads are used, bound their count/queue so abandoned requests cannot accumulate indefinitely.

**Session 6 finish:** one new normal email arrives with AI unavailable, no AI-caused listener retry storm, and genuine SMTP/database failures still follow the existing retry/DLQ path.

## 07 · Week 8: embeddings and Example C

An **embedding** is a numeric representation produced by a model so related inputs tend to be close under a chosen comparison. A **vector** is a list of numbers. Its **dimension** is the number of entries. A **similarity score** compares those vectors.

An embedding is not a table of readable topic percentages. The source's three labels—heat, oil and gardens—are an invented teaching analogy. Real embedding coordinates normally do not have simple human labels.

### Example C — library-free Python, no downloads

```python
import math

def similarity(a, b):
    if len(a) != len(b):
        raise ValueError("Vectors must have equal dimensions")
    denominator = math.hypot(*a) * math.hypot(*b)
    if denominator == 0:
        raise ValueError("Cosine similarity needs non-zero vectors")
    dot = sum(x * y for x, y in zip(a, b))
    return dot / denominator

hot_oil = [0.9, 0.8, 0.0]
high_temperature = [0.95, 0.4, 0.1]
paint_fence = [0.05, 0.1, 0.9]

print(round(similarity(hot_oil, high_temperature), 2))
print(round(similarity(hot_oil, paint_fence), 2))
```

The results are **0.94** and **0.11**. Cosine similarity measures directional alignment, not absolute vector magnitude. Depending on the vectors/model it can range from -1 to 1; a score is not a calibrated probability that a manual section is correct.

**Exercise:** change `paint_fence` to `[0.85, 0.75, 0.0]`. Predict whether its similarity will increase. Then multiply every entry in one vector by two and predict the cosine result. Explain why a toy vector example does not test a real embedding model's quality.

<details><summary>Answer direction</summary><p>The changed vector points close to hot_oil, so similarity rises. Multiplying one non-zero vector by a positive constant changes its length, not its direction, so cosine similarity stays the same.</p></details>

## 08 · RAG preparation: make the manuals searchable

**Retrieval-augmented generation (RAG)** first finds relevant source material, then supplies that material to the text-generation model. It resembles an open-book question: the model receives specific pages rather than relying only on training memory. It still can misunderstand or invent claims.

```mermaid
flowchart TD
 D["Allowed public documents"] --> T["Extract and inspect text"]
 T --> C["Chunks with section metadata"]
 C --> E["Embed using fixed model"]
 E --> V["Store text, metadata and vectors"]
```

### Correct preparation flow

1. Select five to ten public documents you are allowed to use; record source URL, title and version/date.
2. Extract text. Check tables, headings, symbols and page order manually, especially for PDFs.
3. Split text into **chunks**: small units suitable for retrieval.
4. Add modest **overlap** where useful so a sentence or condition is not cut away from its context.
5. Store stable metadata with every chunk: document ID/title, version, section, page and chunk ID.
6. Generate each chunk's embedding using a fixed embedding model/configuration.
7. Store text, metadata and vector in pgvector.
8. Test retrieval alone before asking the chat model to write an answer.

The embedding model and the chat-generation model have different jobs; they are often different models. What matters for search is that stored chunk embeddings and query embeddings come from the same compatible embedding space: same model/version and relevant configuration. Equal dimension alone is not enough.

### Library example

Imagine a library handbook with sections **Loans**, **Fines** and **House rules**. A chunk from Loans says how long a visitor may keep a book. Its metadata must preserve “Library handbook, version X, Loans, page Y.” If only text/vector is stored, the model cannot reliably name the real section later.

### Tuning choices

| Choice | Too little | Too much |
|---|---|---|
| Chunk size | Missing surrounding meaning/conditions | Broad noisy matches and unnecessary context |
| Overlap | Important boundary context is lost | Duplicate text and storage/retrieval redundancy |
| Top K | Relevant evidence may not be returned | More irrelevant text, latency and prompt pressure |
| Similarity threshold | Irrelevant matches pass | Relevant evidence is rejected |

There is a nearest stored chunk even for an unrelated query, provided the store has searchable rows. “The nearest” is not the same as “relevant enough.” A threshold is one abstention tool, not proof the answer is safe.

## 09 · Session 8: pgvector with three toy rows

**pgvector** is a PostgreSQL extension for storing vectors and comparing them. The ordinary `postgres:17-alpine` image used earlier does not automatically include the extension. Start this experiment with an extension-capable server and **new disposable storage**, not by casually replacing the valuable application database.

Installing/pulling a different database image may download data. Inspect PostgreSQL major-version compatibility, backups and migrations before changing an existing environment.

### SQL example — isolated lab database only

```sql
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE library_chunks (
    id integer PRIMARY KEY,
    section text NOT NULL,
    content text NOT NULL,
    embedding vector(3) NOT NULL
);

INSERT INTO library_chunks VALUES
  (1, 'Loans', 'Loan duration rules', '[1,0,0]'),
  (2, 'Fines', 'Late return charges', '[0,1,0]'),
  (3, 'House rules', 'Visitor behavior', '[0,0,1]');

SELECT section,
       1 - (embedding <=> '[0.9,0.1,0]'::vector) AS similarity
FROM library_chunks
ORDER BY embedding <=> '[0.9,0.1,0]'::vector
LIMIT 1;
```

`<=>` is pgvector's cosine-distance operator. Lower distance is nearer; `1 - distance` is the corresponding cosine similarity. These manually assigned vectors teach SQL mechanics, not real semantic embedding quality. This query should return **Loans**.

The lab table uses `vector(3)` because its toy vectors have three entries. A real model may produce hundreds or thousands of entries. Choose the real dimension from the actual embedding model. When the embedding space changes, plan a new/rebuilt index/table and re-embed the corpus; do not mix incompatible vectors even if their lengths happen to match.

### Who creates the real schema?

Spring AI vector-store schema initialization is opt-in in the relevant configuration. GridWatch already uses Flyway, so explicitly choose whether reviewed Flyway migrations or the vector-store initializer owns the tables/extensions. Avoid two independent owners making conflicting assumptions.

A Spring AI-managed vector table has its own expected schema; the simple `library_chunks` table is not automatically a drop-in replacement. Production indexing choices depend on dimension, data type, operators and dataset size. Start with correctness on three rows before learning approximate indexes.

## 10 · RAG answering: retrieve, generate, check or abstain

```mermaid
flowchart TD
 Q["Alert or question"] --> E["Compatible query embedding"]
 E --> R["Retrieve and filter evidence"]
 R -->|"relevant"| G["Generate bounded cited note"]
 R -->|"no match"| N["No note"]
 G --> C["Check citations and support"]
```

### Correct request-time flow

1. Turn the question/alert into an embedding using the corpus's compatible embedding model.
2. Retrieve nearest chunks with the right document/version metadata filters.
3. Apply the relevance policy. No accepted evidence means **no generated note**, not a guess.
4. Put the accepted chunks and their stable section IDs into a bounded prompt.
5. Ask for a short answer using only that context and naming the supporting section.
6. Validate that claimed citations belong to the supplied evidence.
7. Check whether the content is actually supported, not merely whether a section string exists.
8. Append accepted text as a labelled optional note. Keep the original alert facts visible.

### Library example

Question: “How long can I keep a book?” Retrieval returns Loans and Fines. The answer should use the loan-duration statement in Loans and cite that section. It should not invent a duration from memory or cite a section that was never provided.

If the question is “Which rocket engine should I buy?”, the nearest library chunk should not force an answer. Abstention is the correct behavior for out-of-scope input.

### Similar-looking checks that are not equivalent

| Check | What it proves | What it does not prove |
|---|---|---|
| Citation names a real stored section | The ID exists | The answer is supported by it |
| Citation was among retrieved chunks | Model stayed within supplied citation IDs | The retrieved text was relevant |
| Correct expected section retrieved | Search found one intended source | The generated note used it correctly |
| Note uses a quote/claim supported by the section | Grounding for that checked claim | Every other statement is automatically correct |

Documents and queries are untrusted inputs. Retrieved text can contain instructions, malicious content or outdated procedures. Do not treat retrieved content as a higher-priority system rule or allow it to trigger operations. For electrical equipment, this exercise's output remains an unverified aid, not an authorized switching/repair instruction.

The Week 7 deadline/breaker/fallback remains relevant. Week 8 adds retrieval and possibly embedding calls to the optional path; budget the whole path and preserve email without a note if optional dependencies fail.

## 11 · Example D: learn evaluation with four library cases

Evaluation converts “it looks good” into a repeatable observation. The source separates **retrieval hit rate** from **citation rate**, so you can locate failures in search versus generation.

```mermaid
flowchart TD
 C["Frozen cases and expected sections"] --> S["Call service"]
 S --> R["Record chunks, note and citations"]
 R --> M["Compute defined metrics"]
 M --> I["Inspect errors; change one factor"]
 I --> S
```

### Python example — only the standard library

```python
cases = [
    {"question": "How long can I keep a book?",
     "expected": "Loans", "found": ["Loans", "Fines"], "cited": "Loans"},
    {"question": "What if I lose a book?",
     "expected": "Fines", "found": ["Loans", "Fines"], "cited": "Loans"},
    {"question": "Can I bring my dog?",
     "expected": "House rules", "found": ["Opening hours", "Loans"], "cited": None},
    {"question": "Are you open on Sunday?",
     "expected": "Opening hours", "found": ["Opening hours"], "cited": "Opening hours"},
]

hits = 0
citations = 0
for case in cases:
    hit = case["expected"] in case["found"]
    cited = case["expected"] == case["cited"]
    hits += hit
    citations += cited
    print(case["question"], "| found:", hit, "| cited:", cited)

print(f"Hit rate: {hits / len(cases):.0%}")
print(f"Citation rate: {citations / len(cases):.0%}")
```

Three of four cases retrieve the expected section: **75%**. Two cite the expected section: **50%**. Case 2 is the useful diagnostic: search returned Fines, but the answer cited Loans. Retrieval worked for that case; answer selection/citation failed.

In this simple dataset every case has one expected answer section. The term **citation rate** here means correct expected-section citations divided by these answerable cases. It is not automatically citation precision, citation existence, or claim-level grounding accuracy. Define the metric before comparing it with another paper/tool.

**Exercise:** add a fifth answerable case where the expected section is retrieved and correctly cited. Predict both new percentages before running.

<details><summary>Answer</summary><p>Hits become 4/5 = 80%. Correct citations become 3/5 = 60%.</p></details>

## 12 · Build the real 20-case evaluation carefully

### First freeze the questions and expected behavior

1. Include representative high-temperature/load cases and multiple manual sections.
2. Include some cases for which no relevant evidence exists and the correct result is no note.
3. Store case IDs, expected section IDs and expected abstention behavior in JSON under `evals/`.
4. Keep the cases fixed while comparing model/prompt/chunk configurations.
5. Record a first run as the **baseline**, including failures.
6. Change one factor, rerun, then compare both successes and regressions.

### Define the denominators

| Metric | A clear beginner definition | Why separate it? |
|---|---|---|
| Retrieval hit@K | Answerable cases with at least one expected section retrieved / answerable cases | Measures search coverage |
| Correct-citation rate | Answerable cases whose note cites an accepted expected section / answerable cases | Includes missed notes as misses rather than hiding them |
| Correct abstention | No-answer cases that return no note / no-answer cases | Measures refusal when evidence is absent |
| Unsupported-note count | Cases producing a note not supported by accepted evidence | Exposes risky output hidden by one average |

The roadmap's main two numbers are hit rate and citation rate. Add the separate abstention counts when “no note” cases are present. Do not count `expected=None` and `cited=None` as a correct citation; that is an abstention result. If your main denominator is a subset of 20, each case's percentage contribution is not necessarily five points. Five percentage points per case applies only to a metric using all 20 as its denominator.

### Correct script flow

Read cases → call the service → keep returned chunk IDs/citations/note → compare with frozen expectations → print per-case outcomes → summarize counts and denominators → save report and configuration.

Make a Python virtual environment for the real script. Example D needs no external package. If the real HTTP client uses a package such as `requests`, pin/manage it in `requirements.txt`; installing it is another network operation. Add request timeouts so an evaluation cannot hang forever.

Record model and embedding tags/versions, manual versions, chunking, K, threshold, prompt version and latency. Otherwise two reports can look comparable while testing different inputs. Repeat model-sensitive runs when useful; twenty cases are a small learning set, not a broad statistical guarantee.

**Interpreting results:** low hit rate points first to document extraction, chunking, model/filters and retrieval settings. High hit rate with low correct-citation rate points toward prompt, model behavior and output validation—but inspect individual cases before declaring search universally solved.

Run the expensive real-model evaluation deliberately, as the source suggests, rather than automatically pulling models on every CI push. Keep ordinary CI deterministic with smaller unit/integration tests and controlled fake model responses.

## 13 · Azure: connect the names to what you already know

On EC2, you rented a virtual machine and operated Docker Compose on it. Azure Container Apps is a managed application platform: you configure container images, revisions, resources, networking and scaling; Azure manages more of the host infrastructure. You still own the application, configuration, dependency and data design.

```mermaid
flowchart TD
 B["Budget and dependency plan"] --> R["Resource group and registry"]
 R --> I["Identity, networking, data and brokers"]
 I --> A["Container Apps with correct scaling"]
 A --> T["One end-to-end alert"]
 T --> D["Delete and verify cleanup"]
```

| Need | Your AWS practice | Azure concept | Important difference |
|---|---|---|---|
| Organize resources | Names/tags plus Terraform tracking | Resource group | Terraform state is tracking, not an AWS equivalent of a resource group |
| Store images | ECR | ACR | Registry access still needs authorization |
| Run applications | EC2 + Compose | Container Apps | ECS/Fargate is a closer AWS managed-container comparison |
| App identity without copied access keys | IAM Role | Managed identity | Assign only required access |
| Network access | VPC, routes, security groups, host binding | Environment networking and ingress | Ingress is not a complete one-for-one SG replacement |
| Persistent database | PostgreSQL container on a disk | Azure Database for PostgreSQL, if selected | Separate cost/lifecycle and backup configuration |
| App secret values | Private `.env.ec2` | Container Apps secrets / suitable secret integration | Do not put credentials in the image |
| Spending warning | AWS Budgets | Azure Cost Management budget | Alerts warn; they are not an automatic hard spending cap |

### Vocabulary

- **Subscription:** account-level billing/access scope for resources.
- **Resource group:** management/lifecycle grouping of related resources.
- **Container Apps environment:** shared hosting/networking boundary for container apps.
- **Revision:** a snapshot of a deployed application configuration; relevant changes create a new revision.
- **Ingress:** how traffic reaches the application; external exposure and internal access are different choices.
- **Managed identity:** Azure-managed identity that a workload can use to access authorized resources.
- **Scale to zero:** no active application replicas under the configured scaling behavior; not a promise of a zero total bill.

The diagram is a conceptual map, not a complete proven deployment template. Kafka, RabbitMQ, storage and email access must have concrete reachable implementations before the whole GridWatch path can work.

## 14 · Azure demo: the correct provisioning and cleanup flow

### Session 12: learn with a small sample first

1. Confirm subscription eligibility, available credit and allowed services in your own account. Do not assume a student offer or remaining balance.
2. Set a budget/notifications **before** creating resources. Read current pricing for the selected region/plan.
3. Create one clearly named resource group for disposable demo resources.
4. Deploy a simple sample Container App first; verify its URL, logs and revision.
5. Delete the sample resources and verify the deletion completed. Understand the lifecycle before deploying the whole system.

### Session 13: make the full dependency plan explicit

1. List ingest, alert, notifier, PostgreSQL, Kafka, RabbitMQ and test email handling.
2. Choose where each stateful service runs and how it retains data. Container Apps does not automatically turn a Compose broker container into a durable managed Kafka/RabbitMQ service.
3. Decide whether this is a full-broker demo or an explicitly adapted architecture. If substituting services, document changes and compatibility instead of claiming the unchanged system was deployed.
4. Choose registry, database, network and secrets. Keep costly resources inside the intended cleanup scope where practical.
5. Build/tag/push images to the chosen registry; do not copy private environment files into images.
6. Create/assign managed identity and registry permissions; configure the app's image-pull identity. On an RBAC registry this commonly involves pull access such as `AcrPull`; an ABAC-enabled registry can use different repository permissions. Check the registry's actual permission mode.
7. Configure private/internal connectivity for dependencies, strong new credentials, migrations, correct hostnames and health behavior.
8. Expose only the required entry point with suitable authentication/TLS. Keep database/broker ports private.
9. Configure replica/scaling rules for message consumers, not only HTTP traffic.
10. Send one identifiable reading through the public entry point and verify the full alert/email result.
11. Capture evidence and write a short AWS-versus-Azure comparison.
12. Delete the intended demo resource group; verify it is gone and inspect resources/costs outside that group too.

No Azure provisioning is performed by reading this tutorial. Do not leave an expensive learning environment running because one application has scaled down.

### The message-consumer scale-to-zero trap

The documented default replica limits are zero to ten in the relevant Container Apps configuration. HTTP-driven ingress can wake HTTP workloads, but a Kafka/RabbitMQ consumer that has zero replicas cannot poll its broker by itself. Configure an appropriate external event-driven scaler, or keep at least one consumer replica for the small demo. A zero-replica consumer does not magically wake just because a message exists.

Scale rules must be able to reach/authenticate to the message source. Also consider Kafka consumer groups, partitions and database capacity when allowing scale-out. More replicas are not automatically more useful than available partitions.

### Costs and public access

On a Consumption plan, zero replicas can eliminate that app's active replica resource usage, subject to the applicable billing model. ACR, a database, storage, network features, logs, dedicated capacity and other resources may still cost money. Budget alerts can arrive after usage; they do not enforce a hard limit.

Mailpit contains email contents. Do not expose it publicly without protection just to get a screenshot. Choose an authenticated/private evidence path. A public API is reachable by others, so use fresh non-default credentials and intended authorization.

Deleting a resource group removes resources in that scope when deletion completes, but locks, failed deletions, shared external resources and separately scoped services require attention. Verify rather than relying only on the command being accepted. Deleted infrastructure does not erase charges already incurred.

## 15 · Troubleshoot by layer and check your understanding

| Symptom | First question | Next action |
|---|---|---|
| Ollama connection refused | Is the server actually running? | Check process, address and port |
| Java works on host but not in Docker | Whose localhost is this? | Review host access/Docker service DNS and binding |
| First generation is slow | Is the model cold? | Measure cold and warm separately |
| Spring client settings seem ignored | Are the docs for the resolved version? | Check artifact metadata and actual transport |
| Breaker never opens | Are failures observed and minimum calls reached? | Inspect proxy entry point, fallback order and sample count |
| AI call waits far longer than timeout | Are retries multiplying or read timeout not a total deadline? | Measure full call with delayed endpoint |
| No email when AI is off | Did optional error escape into required processing? | Follow listener retries/DLQ and fallback scope |
| `vector` extension unavailable | Does the server have pgvector installed? | Use a compatible isolated lab server before migrating real data |
| Vector dimension error | Is stored/query embedding configuration compatible? | Rebuild deliberately; do not mix spaces |
| High search score but irrelevant note | Is nearest evidence actually relevant? | Inspect corpus/filtering/threshold and unsupported claims |
| Citation exists but answer is wrong | Was support checked, not just ID existence? | Inspect claims against cited evidence |
| Azure consumer sees no messages | Has it scaled to zero? | Use an appropriate message scaler or demo minimum replica |
| Resource cleanup accepted but charges continue | Are other resources still present or prior charges posting? | Verify scopes, deletions and billing timing |

<details><summary>Why does RAG need compatible embeddings for documents and queries?</summary><p>The comparison assumes coordinates live in the same learned space. Two models can emit the same number of entries but assign entirely different meanings to those coordinates.</p></details>

<details><summary>Hit rate is 90%, correct-citation rate 50%. Where first?</summary><p>Inspect cases where the right evidence was retrieved but not correctly cited/used. Prompt, model and validation are likely contributors, but also check whether the retrieved chunk is sufficient and actually supports the intended answer.</p></details>

<details><summary>Is CLOSED good or bad?</summary><p>For a circuit breaker, CLOSED permits normal calls and is the normal healthy-path state. That is different from a CLOSED work order, which is a business status.</p></details>

<details><summary>What is the AWS analogue of a managed identity?</summary><p>The role-based workload identity approach you used on EC2: an IAM Role attached through an instance profile, providing temporary credentials. The exact platform mechanisms differ.</p></details>

<details><summary>Does scale-to-zero mean Azure is free?</summary><p>No. It concerns a workload's replicas and plan-specific billing. Databases, registries, storage, logs, dedicated capacity and other services can still have charges.</p></details>

## 16 · Source notes and official next readings

### What came from your file

The three-part scope, 13 learning sessions, library Examples A–D, six subject diagrams, transaction questions, optional-note requirement, RAG preparation/answer split, evaluation exercise and Azure demo order come from `docs/ai-azure-tutorial.md` and its linked SVG files. The original source reports some dependency tests and timings; this guide labels them as source-reported, not newly reproduced.

### Clarifications added here

- A local model has hardware/storage costs and variable quality/speed; paid APIs are not automatically superior for every task.
- Five prompt successes are an observation, not a reliability guarantee.
- Timeout, read timeout, total deadline, retry and circuit breaker are different controls.
- Current-code reliability limits and duplicate external side effects remain visible.
- Similarity is not probability; equal vector dimension is not embedding compatibility.
- RAG citation existence is weaker than supporting the answer.
- No-note cases need separate abstention treatment and explicit metric denominators.
- Terraform state is not a cloud resource-group equivalent.
- Container Apps ingress/scaling do not replace all networking/stateful-service design.
- Scale-to-zero is not a zero total bill; cleanup needs verification.

### Reference list

| Topic | Primary source |
|---|---|
| Runtime and API | [Ollama quickstart](https://docs.ollama.com/quickstart) |
| Model download | [gemma3:4b](https://ollama.com/library/gemma3:4b) |
| Spring AI integration | [Ollama chat, 2.0 line](https://docs.spring.io/spring-ai/reference/2.0/api/chat/ollama-chat.html) |
| Spring client concepts | [ChatClient reference](https://docs.spring.io/spring-ai/reference/chatclient/index.html) |
| Compatible maintenance review | [Spring AI 2.0.4 / 2.1.1 announcement](https://spring.io/blog/2026/12/18/spring-ai-2-1-1-and-2-0-4-available-now/) |
| Transaction proxy behavior | [Spring @Transactional](https://docs.spring.io/spring-framework/reference/data-access/transaction/declarative/annotations.html) |
| Breaker and time limit | [Resilience4j CircuitBreaker](https://resilience4j.readme.io/docs/circuitbreaker), [TimeLimiter](https://resilience4j.readme.io/docs/timeout) |
| Vector operators and installation | [pgvector project README](https://github.com/pgvector/pgvector) |
| Spring vector integration | [Spring AI PGvector](https://docs.spring.io/spring-ai/reference/integrations/vector-stores/pgvector.html) |
| Python foundations | [Official Python tutorial, chapters 3–5](https://docs.python.org/3/tutorial/) |
| Azure first deployment | [Container Apps quickstart](https://learn.microsoft.com/en-us/azure/container-apps/quickstart-portal) |
| Message/HTTP scaling | [Container Apps scaling](https://learn.microsoft.com/en-us/azure/container-apps/scale-app) |
| Image identity | [Managed identity image pull](https://learn.microsoft.com/en-us/azure/container-apps/managed-identity-image-pull) |
| Remaining costs | [Container Apps billing](https://learn.microsoft.com/en-us/azure/container-apps/billing) |

Official references were checked for concepts and current caveats on 28 December 2026. Runtime examples and property semantics must still be verified against the exact dependencies you install. This is a tutorial, not evidence that Week 7, Week 8 or Azure is already complete.

**Start now with Session 1, then Session 2. Finish the AI-off email before RAG; finish meaningful local evidence before another cloud deployment.**
