# @deckyard/gemini

A client for the [Google™ Gemini™ API](https://ai.google.dev/api) as Google
AI Studio serves it (`generativelanguage.googleapis.com/v1beta`), over raw
HTTPS. It generates content from text and media, with a system
instruction, function calling and a tool loop, structured output, thinking
and safety settings, whole or streamed; counts tokens; makes embeddings; lists models;
uploads media through the Files API; and manages context caches. `call`
reaches every other endpoint.

- [Generating content](generating.md): requests, media, conversations,
  streaming, structured output, thinking, safety, token counts.
- [Function calling](tools.md): declarations, the tool loop, thought
  signatures, passing context to a handler.
- [Embeddings](embeddings.md): one text or many.
- [Files](files.md): uploading media too large to inline.
- [Context caching](caching.md): caching a long prefix once.
- [Cheatsheet](cheatsheet.md): every export.

The deck is one of three thin LLM clients (`openai`, `anthropic`,
`gemini`) with the same shape: `chat(client, request) -> json.Value` over
a request built with `json`, one error struct per vendor, and a tool loop
that runs each requested function through a `func` value. It does not hide
the vendor: requests and replies are Google's own JSON, so every field the
API knows can be set (`json.set`, `withConfig`) and read (`json.get`).
Google also serves an OpenAI-compatible endpoint (`.../v1beta/openai/`),
which the `openai` deck reaches by base URL; this deck is for what that
endpoint leaves out (files, caching, thought signatures, safety feedback).

## Conventions

Snippets assume this import:

```jennifer
import "@deckyard/gemini/" as gemini;
```

## Guides

| Page | What it covers |
|---|---|
| [The client](client.md) | the AI Studio key, retries and timeouts |
| [Generating content](generating.md) | requests, structured output, thinking, safety |
| [Function calling](tools.md) | tool declarations and the tool loop |
| [Embeddings](embeddings.md) | embedding vectors |
| [Files](files.md) | uploading and using files |
| [Context caching](caching.md) | caching a long context between requests |
| [Models](models.md) | listing models and their limits |
| [Errors](errors.md) | `GeminiError` and the error kinds |
| [Not in this version](scope.md) | what the deck does not cover yet |

## Trademarks

Google™, Gemini™ and Vertex AI™ are trademarks of Google LLC. Other product
and company names may be trademarks of their respective owners. They are
used only to identify the products this deck works with. This deck is an
independent project, not affiliated with, sponsored or endorsed by Google
LLC.
