# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.29.0

# gemini - stream: a reply read as it is generated
# (`streamGenerateContent?alt=sse`, over core `sse`), and put together into
# the whole `GenerateContentResponse` at the end. Spliced into gemini.j via
# include.

/** The most parts one streamed reply may hold; more is kind "limit". */
export def const MAX_STREAM_PARTS as int init 4096;

/**
 * A reply being streamed: the open event stream and what has arrived. Read
 * it with `next` until a chunk is `done`, then take the whole reply with
 * `streamReply`. Copies share the connection: go on with the `stream` of
 * the last `Chunk`. It holds the client, and so the API key: do not print
 * it.
 *
 * @field client {Client} the client, for messages
 * @field events {sse.Stream} the event stream under it
 * @field what {string} the request, for messages
 * @field head {json.Value} the reply's fields other than `candidates`, as they have arrived (the
 *   last `usageMetadata` wins)
 * @field candidate {json.Value} the candidate's fields other than `content`, as they have arrived
 * @field parts {list of json.Value} the parts so far; a text part's `text` is kept in `texts`
 * @field texts {list of list of string} each part's text so far, in the pieces `grown` keeps; `[]`
 *   for a part without text
 * @field reply {json.Value} the whole reply, once `done`
 * @field done {bool} whether the reply has ended
 */
export def struct Stream {
    client as Client,
    events as sse.Stream,
    what as string,
    head as json.Value,
    candidate as json.Value,
    parts as list of json.Value,
    texts as list of list of string,
    reply as json.Value,
    done as bool
};

/**
 * One event of a streamed reply.
 *
 * @field text {string} answer text that arrived, `""` for none
 * @field thoughts {string} thought summary text that arrived (`withThoughts`), `""` for none
 * @field event {json.Value} the event: a partial `GenerateContentResponse` as Google sent it; JSON
 *   `null` when `done`
 * @field done {bool} whether the reply has ended; `text` and `thoughts` are then `""`
 * @field stream {Stream} the stream to read on from
 */
export def struct Chunk {
    text as string,
    thoughts as string,
    event as json.Value,
    done as bool,
    stream as Stream
};

/**
 * Send a request with streaming on (`streamGenerateContent?alt=sse`) and
 * return once the reply has begun: the status was 200 and the head is
 * read. The client's settings apply: base URL, key, TLS, plain http only
 * to this machine unless allowed, `maxBytes` over the whole stream, and
 * its timeout as the longest wait for the next byte. Opening is retried as
 * any request is (a 408, 409, 429 or 5xx answer, a network failure before
 * the request was sent); once the reply has begun nothing is sent again.
 *
 * @param c {Client} the client
 * @param req {json.Value} the request, from `newRequest`; one candidate only
 * @return {Stream} the stream, nothing of the reply read yet
 * @throws {GeminiError} kind "gemini" when the request is malformed or asks for more than one
 *   candidate, the client would send the key over plain http to another machine, the API refuses
 *   the request (its status, `googleStatus` and `reason`), or the answer is not an event stream
 * @throws {Error} kind "limit" when the request is over 100 MB; "timeout", "net", "closed" or
 *   "cancelled" as for `chat`
 * @example
 *   def s as gemini.Stream init gemini.openStream($c, $req);
 */
export func openStream(c as Client, req as json.Value) as Stream {
    def name as string init requestModel($req);
    def what as string init "streamGenerateContent " + $name;
    if (json.typeOf($req, "/generationConfig/candidateCount") == "int" and
        json.asInt($req, "/generationConfig/candidateCount") != 1) {
        fail($what + ": a stream carries one candidate: leave candidateCount out or set it to 1");
    }
    def body as string init json.encode(json.remove($req, "/model"));
    if (encoding.lenBytes($body) > MAX_REQUEST_BYTES) {
        failLimit(io.sprintf(
            "%s: the request is over %d bytes: upload large media with uploadFile",
            $what,
            MAX_REQUEST_BYTES));
    }
    checkUrl($c);
    if (len($c.apiKey) > 1024 or not regex.matches(KEY_FORM, $c.apiKey)) {
        fail("the client's API key was changed to something that is not a key");
    }
    def url as string init apiUrl($c, "/" + $name + ":streamGenerateContent?alt=sse");
    def headers as map of string to string init {
        "x-goog-api-key": $c.apiKey,
        "Content-Type": "application/json"
    };
    def options as http.Options init httpOptions($c.timeoutMs, $c.maxBytes, $c.tls);
    def tries as int init 0;
    while (true) {
        def wait as int init -1;
        try {
            def events as sse.Stream init sse.open("POST", $url, $headers, $body, $options);
            return Stream{
                client: $c,
                events: $events,
                what: $what,
                head: json.map(),
                candidate: json.map(),
                parts: [],
                texts: [],
                reply: json.decode("null"),
                done: false
            };
        } catch (e) {
            if ($e.kind == "sse") {
                def se as sse.SseError init $e;
                if ($se.status == 200) {
                    fail($what + ": the answer is not an event stream (Content-Type " +
                        shown(headerOf($se.headers, "content-type")) + ")");
                }
                def r as http.BytesResponse init http.BytesResponse{
                    status: $se.status,
                    statusText: "the request was refused",
                    headers: $se.headers,
                    body: encoding.encode("utf-8", $se.body)
                };
                if ($tries < $c.retries and retryable($r.status)) {
                    $wait = retryWait($c, $r, $tries);
                }
                if ($wait < 0 or $wait > MAX_RETRY_WAIT_MS) {
                    checkStatus($c, $r, $what);
                    fail($what + ": HTTP " + convert.toString($se.status));
                }
            } elseif ($e.kind == "net") {
                def ne as net.NetError init $e;
                if ($ne.sent or $tries >= $c.retries) {
                    throw $ne;
                }
                $wait = backoffWait($c, $tries);
            } else {
                streamFailure($c, $e.kind, $e.message, $what);
            }
        }
        if ($wait > 0) {
            time.sleep(time.fromMilliseconds($wait));
        }
        $tries = $tries + 1;
    }
}

/**
 * The next event of a streamed reply, taken in: its text and thought
 * summary, and the event itself (function calls, signatures, usage and the
 * finish reason come in events too, some without text). At the end of the
 * stream the chunk is `done` and the stream holds the whole reply; reading
 * a done stream returns `done` again. Any failure closes the stream.
 *
 * @param s {Stream} the stream
 * @return {Chunk} the event and the stream to go on with
 * @throws {GeminiError} kind "gemini" when the API sends an error in the stream (its `status` and
 *   `googleStatus`), or a malformed event
 * @throws {Error} kind "closed" when the stream ends before the reply did (no finish reason and no
 *   blocked prompt); "limit" when the stream is over the client's `maxBytes`, an event over 16 MiB
 *   or the reply over `MAX_STREAM_PARTS` parts; "timeout" when no byte came within the client's
 *   timeout; "net" or "cancelled", unchanged
 * @example
 *   while (true) {
 *       def ch as gemini.Chunk init gemini.next($s);
 *       $s = $ch.stream;
 *       if ($ch.done) {
 *           break;
 *       }
 *       io.printf("%s", $ch.text);
 *   }
 */
export func next(s as Stream) as Chunk {
    if ($s.done) {
        return Chunk{text: "", thoughts: "", event: json.decode("null"), done: true, stream: $s};
    }
    def st as Stream init $s;
    def r as sse.Read;
    try {
        $r = sse.next($st.events);
    } catch (e) {
        sse.close($st.events);
        if ($e.kind == "net") {
            def ne as net.NetError init $e;
            throw $ne;
        }
        streamFailure($st.client, $e.kind, $e.message, $st.what);
    }
    $st.events = $r.stream;
    if ($r.done) {
        $st = finishStream($st);
        return Chunk{text: "", thoughts: "", event: json.decode("null"), done: true, stream: $st};
    }
    try {
        return takeEvent($st, $r.event.data);
    } catch (e) {
        sse.close($st.events);
        throw $e;
    }
}

/**
 * End a stream early (safe twice, and after the end). From another task,
 * it ends a `next` waiting there with kind "closed".
 *
 * @param s {Stream} the stream
 * @return {null} nothing
 */
export func closeStream(s as Stream) as null {
    sse.close($s.events);
}

/**
 * The whole reply of a stream that is `done`, as `chat` would have
 * returned it: a `GenerateContentResponse` with one candidate (none for a
 * blocked prompt), its parts as they arrived, thought signatures kept, and
 * runs of plain text parts joined. `text`, `thoughts`, `toolCalls`,
 * `usage`, `blockReason`, `addReply` and `addToolResults` take it.
 *
 * @param s {Stream} the stream, read with `next` until a chunk was `done`
 * @return {json.Value} the reply
 * @throws {GeminiError} kind "gemini" when the stream is not done
 * @example
 *   $req = gemini.addReply($req, gemini.streamReply($s));
 */
export func streamReply(s as Stream) as json.Value {
    if (not $s.done) {
        fail($s.what + ": the stream is not done: read it with next until a chunk is done");
    }
    return $s.reply;
}

/**
 * Throw the failure of opening or reading a stream with the deck's
 * message: the generic kinds keep their kind, anything else is kind
 * "gemini".
 *
 * @param c {Client} the client, for redaction
 * @param kind {string} the caught kind
 * @param message {string} the caught message
 * @param what {string} the request
 */
func streamFailure(c as Client, kind as string, message as string, what as string) {
    def text as string init redacted($c, $message, 300);
    if ($kind == "cancelled") {
        throw Error{kind: "cancelled", message: "gemini: " + $what + ": " + $text};
    }
    if ($kind == "limit") {
        failLimit($what + ": " + $text);
    }
    if ($kind == "timeout") {
        throw Error{
            kind: "timeout",
            message: io.sprintf("gemini: %s: nothing within %d ms: %s", $what, $c.timeoutMs, $text)
        };
    }
    if ($kind == "closed") {
        throw Error{
            kind: "closed",
            message: "gemini: " + $what + ": the server closed the connection: " + $text
        };
    }
    fail($what + ": " + $text);
}

/**
 * A header of a lower-cased header map, `""` when absent.
 *
 * @param headers {map of string to string} the headers
 * @param name {string} the name, lower case
 * @return {string} the value
 */
func headerOf(headers as map of string to string, name as string) as string {
    if (maps.has($headers, $name)) {
        return $headers[$name];
    }
    return "";
}

/**
 * Copy every member of an object into another, all but one.
 *
 * @param into {json.Value} the target object
 * @param from {json.Value} the source object
 * @param skip {string} a key not copied
 * @return {json.Value} the target
 */
func mergedMembers(into as json.Value, from as json.Value, skip as string) as json.Value {
    def out as json.Value init $into;
    for (def k in json.keys($from)) {
        if ($k != $skip) {
            def at as string init "/" + strings.replace(strings.replace($k, "~", "~0"), "/", "~1");
            $out = json.set($out, $at, json.get($from, $at));
        }
    }
    return $out;
}

/**
 * Whether a part is text and nothing else joining would lose: only `text`
 * and `thought`.
 *
 * @param p {json.Value} the part
 * @return {bool} true when it may join or be joined
 */
func plainText(p as json.Value) as bool {
    for (def k in json.keys($p)) {
        if ($k != "text" and $k != "thought") {
            return false;
        }
    }
    return json.typeOf($p, "/text") == "string";
}

/**
 * Add a piece to a text that grows with every event. The text is kept as a
 * short list, entry `k` either `""` or 2^k pieces joined, later entries the
 * older text: a stream is a value and copied from event to event, so one
 * string, or one entry per piece, would be copied whole each time.
 *
 * @param parts {list of string} the text so far, `[]` to start
 * @param piece {string} the piece, `""` for none
 * @return {list of string} the text with the piece; `joined` reads it
 */
func grown(parts as list of string, piece as string) as list of string {
    if ($piece == "") {
        return $parts;
    }
    def out as list of string init $parts;
    def carry as string init $piece;
    for (def k in 0..len($out)) {
        if ($out[$k] == "") {
            $out[$k] = $carry;
            return $out;
        }
        $carry = $out[$k] + $carry;
        $out[$k] = "";
    }
    $out[] = $carry;
    return $out;
}

/**
 * The text `grown` built up.
 *
 * @param parts {list of string} its pieces
 * @return {string} the text
 */
func joined(parts as list of string) as string {
    return strings.join(lists.reverse($parts), "");
}

/**
 * Throw the error an event carries: the API failed after the reply began.
 *
 * @param s {Stream} the stream
 * @param v {json.Value} the event, with an `error` object
 * @throws {GeminiError} kind "gemini", always
 */
func failEvent(s as Stream, v as json.Value) {
    def why as string init "an error in the stream";
    if (json.typeOf($v, "/error/message") == "string") {
        $why = json.asString($v, "/error/message");
    }
    def code as int init 0;
    if (json.typeOf($v, "/error/code") == "int") {
        def digits as string init json.encode(json.get($v, "/error/code"));
        # a code past any status is none
        if (regex.matches('^[0-9]{1,9}$', $digits)) {
            $code = convert.toInt($digits);
        }
    }
    def status as string init "";
    if (json.typeOf($v, "/error/status") == "string") {
        $status = cleaned(json.asString($v, "/error/status"), 64);
    }
    def tail as string init "in the stream";
    if ($code != 0) {
        $tail = $tail + ", HTTP " + convert.toString($code);
    }
    if ($status != "") {
        $tail = $tail + " " + $status;
    }
    throw GeminiError{
        kind: "gemini",
        message: "gemini: " + $s.what + ": " + redacted($s.client, $why, 500) + " (" + $tail + ")",
        status: $code,
        googleStatus: $status,
        reason: cleaned(detailField($v, "google.rpc.ErrorInfo", "reason"), 64),
        blockReason: "",
        retryAfterMs: durationMs(detailField($v, "google.rpc.RetryInfo", "retryDelay")),
        limits: {}
    };
}

/**
 * Take in one event: a `GenerateContentResponse` with the next parts of
 * the one candidate. A plain text part that follows one of its kind
 * (thought or not) joins it.
 *
 * @param s {Stream} the stream
 * @param data {string} the event's data
 * @return {Chunk} what it added
 */
func takeEvent(s as Stream, data as string) as Chunk {
    def st as Stream init $s;
    def v as json.Value;
    try {
        $v = json.decode($data);
    } catch (e) {
        if ($e.kind == "limit") {
            throw $e;
        }
        fail($st.what + ": an event is not JSON: \"" + redacted($st.client, $data, 200) + "\"");
    }
    if (json.typeOf($v) != "map") {
        fail($st.what + ": an event is a " + json.typeOf($v) + ", not an object");
    }
    if (not lists.contains(["missing", "null"], json.typeOf($v, "/error"))) {
        failEvent($st, $v);
    }
    $st.head = mergedMembers($st.head, $v, "candidates");
    def t as string init json.typeOf($v, "/candidates");
    if ($t == "missing" or $t == "null") {
        return Chunk{text: "", thoughts: "", event: $v, done: false, stream: $st};
    }
    if ($t != "list" or json.length($v, "/candidates") > 1) {
        fail($st.what + ": an event's candidates are not a list of one");
    }
    if (json.length($v, "/candidates") == 0) {
        return Chunk{text: "", thoughts: "", event: $v, done: false, stream: $st};
    }
    def cand as json.Value init json.get($v, "/candidates/0");
    if (json.typeOf($cand) != "map" or
        (json.typeOf($cand, "/index") == "int" and intAt($cand, "/index") != 0)) {
        fail($st.what + ": an event's candidate is not the first one");
    }
    $st.candidate = mergedMembers($st.candidate, $cand, "content");
    def pt as string init json.typeOf($cand, "/content/parts");
    if ($pt == "missing" or $pt == "null") {
        return Chunk{text: "", thoughts: "", event: $v, done: false, stream: $st};
    }
    if ($pt != "list") {
        fail($st.what + ": an event's parts are not a list");
    }
    def text as list of string init [];
    def thoughts as list of string init [];
    for (def i in 0..json.length($cand, "/content/parts")) {
        def p as json.Value init json.get($cand, "/content/parts/" + convert.toString($i));
        if (json.typeOf($p) != "map") {
            fail($st.what + ": a part is not an object");
        }
        def thought as bool init json.typeOf($p, "/thought") == "bool" and
            json.asBool($p, "/thought");
        def isText as bool init json.typeOf($p, "/text") == "string";
        def piece as string init "";
        if ($isText) {
            $piece = json.asString($p, "/text");
            if ($thought) {
                $thoughts[] = $piece;
            } else {
                $text[] = $piece;
            }
            def last as int init len($st.parts) - 1;
            if ($last >= 0 and plainText($p) and plainText($st.parts[$last]) and
                (json.typeOf($st.parts[$last], "/thought") == "bool" and
                json.asBool($st.parts[$last], "/thought")) == $thought) {
                $st.texts[$last] = grown($st.texts[$last], $piece);
                continue;
            }
        }
        if (len($st.parts) >= MAX_STREAM_PARTS) {
            failLimit(io.sprintf(
                "%s: the reply has more than %d parts",
                $st.what,
                MAX_STREAM_PARTS));
        }
        if ($isText) {
            $p = json.set($p, "/text", "");
        }
        $st.parts[] = $p;
        $st.texts[] = grown([], $piece);
    }
    return Chunk{
        text: strings.join($text, ""),
        thoughts: strings.join($thoughts, ""),
        event: $v,
        done: false,
        stream: $st
    };
}

/**
 * Put a stream's reply together as a `GenerateContentResponse` with one
 * candidate (none for a blocked prompt without parts), and check that it
 * ended: a finish reason or a blocked prompt.
 *
 * @param s {Stream} the stream, its events read
 * @return {Stream} the stream, done, its `reply` set
 * @throws {Error} kind "closed" when the reply has neither
 */
func finishStream(s as Stream) as Stream {
    def st as Stream init $s;
    def raw as json.Value init $st.head;
    if (len($st.parts) > 0 or json.length($st.candidate) > 0) {
        def parts as list of json.Value init [];
        for (def i in 0..len($st.parts)) {
            def p as json.Value init $st.parts[$i];
            if (json.typeOf($p, "/text") == "string") {
                $p = json.set($p, "/text", joined($st.texts[$i]));
            }
            $parts[] = $p;
        }
        def content as json.Value init json.map({"role": "model"});
        $content = json.set($content, "/parts", json.list($parts));
        $raw = json.set(
            $raw,
            "/candidates",
            json.list([json.set($st.candidate, "/content", $content)]));
    }
    def finished as bool init json.typeOf($raw, "/candidates/0/finishReason") == "string" and
        json.asString($raw, "/candidates/0/finishReason") != "";
    def blocked as bool init json.typeOf($raw, "/promptFeedback/blockReason") == "string" and
        json.asString($raw, "/promptFeedback/blockReason") != "";
    if (not $finished and not $blocked) {
        throw Error{
            kind: "closed",
            message: "gemini: " + $st.what +
                ": the stream ended before the reply did (no finish reason)"
        };
    }
    $st.reply = $raw;
    $st.done = true;
    return $st;
}
