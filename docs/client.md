# The client

`client(apiKey)` takes an AI Studio API key, sent in the `x-goog-api-key`
header on every request, never in the URL (`?key=`) and never in an error
message: a server that echoes it has it replaced by `<api key>`. The
free tier needs no billing account; it answers over its rate limits with
`429 RESOURCE_EXHAUSTED`, which the client retries.

```jennifer
use os;
use json;
use io;

def c as gemini.Client init gemini.client(os.getEnv("GEMINI_API_KEY"));
$c = gemini.withTimeout($c, 600000);     # a long generation: 10 minutes
$c = gemini.withRetries($c, 5);
def req as json.Value init gemini.addUserText(gemini.newRequest("gemini-3.8-flash"), "Hello!");
io.printf("%s\n", gemini.text(gemini.chat($c, $req)));
```

| Setting | Default | Range |
|---|---|---|
| `withTimeout(c, ms)` | 300000 ms per attempt | 1000 to 3600000 |
| `withRetries(c, n)` | 3 retries of a 408, 409, 429 or 5xx, or a network failure before the request was sent | 0 to 10 |
| `withBackoff(c, ms)` | 1000 ms, doubled per retry, at most 30 s | 0 to 60000 |
| `withMaxBytes(c, most)` | 32 MiB per reply | 64 KiB to 1 GiB |
| `withBaseUrl(c, url)` | `https://generativelanguage.googleapis.com` | any http(s) URL |
| `withTls(c, tls)` | full certificate checks | `caCert`, `skipVerify` |
| `withPlainHttp(c)` | plain http only to this machine | |
| `withMaxToolInput(c, most)` | 1 MiB of arguments per tool call | 1024 to 1073741824 |
| `withUploadTimeout(c, ms)` | 5 min plus 1 min per 100 MB | 1000 to 86400000 |

A 408, 409, 429 or 5xx answer is retried, and so is a network failure
(kind `"net"`, a `net.NetError`) before the whole request was sent: a
refused connection, a failed lookup or TLS handshake, a reset while
sending (`sent` false). Once the request was sent in full nothing is sent
again, whatever the method: a reset or a close before or during the
answer (`sent` true) and an answer broken off mid-way (kind `"closed"`)
may come after the server acted on it. A retry waits what the
server asked for: the `retry-after-ms` header, else `retry-after` (seconds
or an HTTP date), or the `retryDelay` of a `google.rpc.RetryInfo` in the
error, whichever is longer. Otherwise it backs off from `withBackoff`,
with up to a quarter more at random. A server asking for more than a
minute (a daily quota) is not retried: the error's `retryAfterMs` says how
long, and its `limits` holds the rate-limit headers. Every method is
retried, `generateContent` too; Google bills only answered requests. An
upload's data step is the exception; it has its own deadline
(`withUploadTimeout`).

Every request has a deadline and every reply a cap; a request body is at
most 100 MB, Google's own limit (larger media goes through
[Files](files.md)). `withBaseUrl` points the client at a proxy or gateway
serving the same API; plain `http` is refused there unless the host is
this machine (`127.0.0.1`, `localhost`, `[::1]`) or `withPlainHttp` allows
it, since the key would cross the network in clear.
