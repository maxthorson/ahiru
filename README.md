# Ahiru

An evidence-first local learning app. Paste a lecture or meeting transcript,
investigate extracted concepts, and inspect the evidence behind every displayed
claim.

## Run

```bash
npm install
npm run dev
```

## Local meeting analysis

Meeting facts are extracted from the pasted transcript on this Mac. Actions,
decisions, blockers, risks, dependencies, metrics, corrections, and exclusions
are stored with their exact transcript passage. A local Ollama audit may add
evidence markers, but an unquoted model statement is never shown as a fact.

Install the Ollama desktop app to use local-model auditing. When Ollama is
running but has no local models, Ahiru can download `qwen3:8b`, a balanced
general-purpose model for a 16 GB Apple Silicon Mac. On this Mac it will prefer
the already-installed `qwen3.6:latest` model.

## Free web research

General concept research uses public no-key services—Wikipedia, OpenAlex, and
Crossref—so no paid search subscription is required. Web research is not used
to invent or verify private meeting facts.

## Verify the supplied meeting fixture

```bash
npm test
npm run build
```
