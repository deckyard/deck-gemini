# Models

The model is part of the request: `newRequest("gemini-3.8-flash")` puts
`"model": "models/gemini-3.8-flash"` in it, as in Google's own
`GenerateContentRequest`, and `chat` moves it into the URL. One value then
carries everything a call needs, so `chat`, `countTokens`, `createCache`
and `runTools` take it whole, and a conversation is one value to keep.

Model names change often; list what the key may use with `models`:

```jennifer
for (def m in gemini.models($c)) {
    io.printf("%s in %d out %d %v\n", $m.name, $m.inputTokenLimit, $m.outputTokenLimit, $m.methods);
}
```

In November 2026 Google lists, among others, `gemini-4-carbon`,
`gemini-4-argon`, `gemini-4-hydrogen`, `gemini-3.8-flash`,
`gemini-3.6-flash`, `gemini-3.5-flash-lite` and `gemini-3.1-flash-lite`
for generation, and `gemini-embedding-2` (multimodal) and
`gemini-embedding-001` (text, with task types) for embeddings. The
`gemini-2.5-flash` and `gemini-2.5-pro` are deprecated (from 1 December
2026 their requests go to `gemini-3.5-flash-lite` and `gemini-3.8-flash`). Aliases such as `gemini-flash-latest`
follow the newest model.
