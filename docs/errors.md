# Errors

| Kind | Struct | When |
|---|---|---|
| `"gemini"` | `GeminiError` | the API refused a request (`status` its HTTP status), or the deck refused an argument or the answer was malformed (`status` 0) |
| `"gemini.blocked"` | `GeminiError` | `text` or `textJson` of a reply without an answer: a blocked prompt or an answer stopped for its content |
| `"limit"` | `Error` | a reply over the cap, a request over 100 MB, more pages than `MAX_PAGES` or pages over the reply cap together (a tool loop out of turns is not one: it returns with `stopped` `"maxTurns"`) |
| `"timeout"` | `Error` | no answer within the deadline, a file still processing |
| `"net"` | `net.NetError` | the network failed: `reason` `refused`, `reset`, `unreachable`, `dns`, `tls`, `closed` or `other`, `sent` and `replied` say how far the exchange got; passed on as it is |
| `"closed"` | `Error` | the server closed the connection mid-answer |
| `"cancelled"` | `Error` | the task running the call was cancelled |

`GeminiError` carries Google's error: `status` (the HTTP status, as in
the openai and anthropic decks), `googleStatus` (`INVALID_ARGUMENT`, `PERMISSION_DENIED`, `NOT_FOUND`,
`RESOURCE_EXHAUSTED`, `INTERNAL`, `UNAVAILABLE`, ...), `reason` (the
`reason` of a `google.rpc.ErrorInfo`, such as `API_KEY_INVALID`) and
`retryAfterMs`, and `limits`, the answer's rate-limit headers with
lower-case names (`x-ratelimit-*`, `retry-after`, `retry-after-ms`;
Google's API sends few of them). Match the kind, then read the fields; never match the
message:

```jennifer
try {
    $reply = gemini.chat($c, $req);
} catch (e) {
    if ($e.kind != "gemini") {
        throw $e;
    }
    def g as gemini.GeminiError init $e;
    if ($g.googleStatus == "RESOURCE_EXHAUSTED") {
        io.printf("over quota; wait %d ms\n", $g.retryAfterMs);
    } elseif ($g.reason == "API_KEY_INVALID") {
        io.printf("check GEMINI_API_KEY\n");
    } else {
        throw $e;
    }
}
```

A blocked prompt (`promptFeedback.blockReason`) or an answer stopped with
`SAFETY`, `RECITATION` or another finish reason in
`BLOCKED_FINISH_REASONS` is **data, not an error**: the API answered 200,
and the reply holds what a caller needs to decide (the safety ratings,
citations, the token usage, a partial answer). `chat` returns it and
`blockReason(reply)` names it. It cannot pass unseen: `text` and
`textJson` throw `GeminiError` kind `"gemini.blocked"` with `status` 200,
`blockReason` the reason (`googleStatus` stays `""`, as no Google error
came) and `reason` `PROMPT_BLOCKED` or `RESPONSE_BLOCKED`. See
[Generating content](generating.md#safety).
