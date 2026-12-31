# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.29.0

# gemini - white-box tests for the stream topic and `jsonSchemaTool`.
# Spliced into gemini_test.j via include.

# the stream path of the test model
def const STREAM_PATH as string init "POST /v1beta/models/gemini-3.8-flash:streamGenerateContent";

/**
 * A fake answer that is an event stream of JSON events.
 *
 * @param events {list of string} each event's data
 * @return {string} the answer for `startFake`
 */
func sseAnswer(events as list of string) as string {
    def body as string init "";
    for (def e in $events) {
        $body = $body + "data: " + $e + "\r\n\r\n";
    }
    return "200\nContent-Type: text/event-stream\n\n" + $body;
}

/**
 * Read a stream to its end.
 *
 * @param s {Stream} the stream
 * @return {list of Chunk} every chunk, the done one last
 */
func readAll(s as Stream) as list of Chunk {
    def st as Stream init $s;
    def out as list of Chunk init [];
    while (true) {
        def ch as Chunk init next($st);
        $st = $ch.stream;
        $out[] = $ch;
        if ($ch.done) {
            return $out;
        }
    }
    return $out;
}

/**
 * Open a stream on a fake and read it to its end.
 *
 * @param c {Client} the client
 * @param req {json.Value} the request
 * @return {Stream} the stream, done
 */
func streamed(c as Client, req as json.Value) as Stream {
    def chunks as list of Chunk init readAll(openStream($c, $req));
    return $chunks[len($chunks) - 1].stream;
}

# a streamed answer: thought pieces, text pieces, a signed text part, a
# signed call, the finish with usage
def const STREAMED as list of string init [
    '{"candidates": [{"content": {"role": "model", "parts": [{"text": "The user wants ",' +
        ' "thought": true}]}, "index": 0}], "modelVersion": "gemini-3.8-flash",' +
        ' "responseId": "r-1"}',
    '{"candidates": [{"content": {"role": "model", "parts": [{"text": "the weather.",' +
        ' "thought": true}]}, "index": 0}]}',
    '{"candidates": [{"content": {"role": "model", "parts": [{"text": "Let me "},' +
        ' {"text": "check."}]}, "index": 0}]}',
    '{"candidates": [{"content": {"role": "model", "parts": [{"text": "",' +
        ' "thoughtSignature": "c2lnLXRleHQ="}]}, "index": 0}]}',
    '{"candidates": [{"content": {"role": "model", "parts": [{"functionCall": {"id": "call-1",' +
        ' "name": "getWeather", "args": {"city": "Paris"}},' +
        ' "thoughtSignature": "c2lnLWNhbGw="}]}, "finishReason": "STOP", "index": 0,' +
        ' "safetyRatings": []}], "usageMetadata": {"promptTokenCount": 20,' +
        ' "candidatesTokenCount": 9, "thoughtsTokenCount": 7, "totalTokenCount": 36},' +
        ' "modelVersion": "gemini-3.8-flash", "responseId": "r-1"}'
];

func testStreamPutsTheReplyTogether() {
    def f as Fake init startFake({STREAM_PATH: sseAnswer(STREAMED)});
    def req as json.Value init addUserText(newRequest("gemini-3.8-flash"), "Weather in Paris?");
    def chunks as list of Chunk init readAll(openStream(fakeClient($f), $req));
    def seen as list of string init stopFake($f);
    testing.assertEqual(len($seen), 1);
    testing.assertContains(
        $seen[0],
        "POST /v1beta/models/gemini-3.8-flash:streamGenerateContent?alt=sse|x-goog-api-key=" + KEY);
    # the model goes into the path, not the body
    testing.assertFalse(json.has(seenBody($seen[0]), "/model"));
    testing.assertEqual(
        json.asString(seenBody($seen[0]), "/contents/0/parts/0/text"),
        "Weather in Paris?");
    # one chunk per event, then done
    testing.assertEqual(len($chunks), 6);
    testing.assertEqual($chunks[0].thoughts, "The user wants ");
    testing.assertEqual($chunks[0].text, "");
    testing.assertEqual($chunks[2].text, "Let me check.");
    testing.assertEqual($chunks[4].text, "");
    testing.assertEqual(json.asString($chunks[4].event, "/candidates/0/finishReason"), "STOP");
    testing.assertTrue($chunks[5].done);
    testing.assertEqual(json.typeOf($chunks[5].event), "null");
    # the whole reply, as chat would have returned it
    def reply as json.Value init streamReply($chunks[5].stream);
    testing.assertEqual(text($reply), "Let me check.");
    testing.assertEqual(thoughts($reply), "The user wants the weather.");
    testing.assertEqual(finishReason($reply), "STOP");
    testing.assertEqual(usage($reply).totalTokens, 36);
    testing.assertEqual(json.asString($reply, "/responseId"), "r-1");
    testing.assertEqual(json.asString($reply, "/candidates/0/content/role"), "model");
    # plain text runs joined; the signed parts kept as they came
    testing.assertEqual(
        json.encode(json.get($reply, "/candidates/0/content/parts")),
        '[{"text":"The user wants the weather.","thought":true},{"text":"Let me check."},' +
            '{"text":"","thoughtSignature":"c2lnLXRleHQ="},{"functionCall":{"id":"call-1",' +
            '"name":"getWeather","args":{"city":"Paris"}},"thoughtSignature":"c2lnLWNhbGw="}]');
    def calls as list of ToolCall init toolCalls($reply);
    testing.assertEqual(len($calls), 1);
    testing.assertEqual($calls[0].id, "call-1");
    # the conversation goes on with the reply as received
    def more as json.Value init addToolResults(
        addReply($req, $reply),
        $calls,
        [json.decode('{"celsius": 21}')]);
    testing.assertEqual(
        json.asString($more, "/contents/1/parts/3/thoughtSignature"),
        "c2lnLWNhbGw=");
    testing.assertEqual(json.length($more, "/contents"), 3);
    # a done stream stays done
    def again as Chunk init next($chunks[5].stream);
    testing.assertTrue($again.done);
    closeStream($chunks[5].stream);
}

func testStreamBlockedPrompt() {
    def f as Fake init startFake({
        STREAM_PATH: sseAnswer([
            '{"promptFeedback": {"blockReason": "SAFETY",' +
                ' "safetyRatings": [{"category": "HARM_CATEGORY_DANGEROUS_CONTENT",' +
                ' "probability": "HIGH", "blocked": true}]},' +
                ' "usageMetadata": {"promptTokenCount": 11, "totalTokenCount": 11}}'
        ])
    });
    def s as Stream init streamed(fakeClient($f), addUserText(newRequest("gemini-3.8-flash"), "x"));
    stopFake($f);
    def reply as json.Value init streamReply($s);
    testing.assertEqual(blockReason($reply), "SAFETY");
    testing.assertFalse(json.has($reply, "/candidates"));
    try {
        text($reply);
        missed("a blocked prompt");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini.blocked");
    }
}

func testStreamRefusedAndRetried() {
    def busy as string init "503\nRetry-After: 0\nContent-Type: application/json\n\n" +
        '{"error": {"code": 503, "message": "The model is overloaded.", "status": "UNAVAILABLE"}}';
    def f as Fake init startFake({
        STREAM_PATH: $busy + NEXT +
            sseAnswer([
            '{"candidates": [{"content": {"role": "model", "parts": [{"text": "Hi"}]},' +
                ' "finishReason": "STOP", "index": 0}]}'
        ]),
        "POST /v1beta/models/bad:streamGenerateContent": answer(
            400,
            '{"error": {"code": 400, "message": "API key not valid: ' + KEY +
                '", "status": "INVALID_ARGUMENT",' +
                ' "details": [{"@type": "type.googleapis.com/google.rpc.ErrorInfo",' +
                ' "reason": "API_KEY_INVALID"}]}}'),
        "POST /v1beta/models/json:streamGenerateContent": answer(200, '{"candidates": []}')
    });
    def c as Client init fakeClient($f);
    # a 503 before the stream began is tried again
    def s as Stream init streamed($c, addUserText(newRequest("gemini-3.8-flash"), "x"));
    testing.assertEqual(text(streamReply($s)), "Hi");
    # a 400 is not, and is the deck's error with Google's fields, the key hidden
    try {
        openStream($c, addUserText(newRequest("bad"), "x"));
        missed("a 400");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini");
        def g as GeminiError init $e;
        testing.assertEqual($g.status, 400);
        testing.assertEqual($g.googleStatus, "INVALID_ARGUMENT");
        testing.assertEqual($g.reason, "API_KEY_INVALID");
        testing.assertContains($g.message, "streamGenerateContent models/bad");
        testing.assertFalse(strings.contains($g.message, KEY));
    }
    # a 200 that is not an event stream
    try {
        openStream($c, addUserText(newRequest("json"), "x"));
        missed("not an event stream");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini");
        testing.assertContains($e.message, "not an event stream");
    }
    def seen as list of string init stopFake($f);
    testing.assertEqual(len($seen), 4);
}

func testStreamErrorEventAndCutShort() {
    def f as Fake init startFake({
        STREAM_PATH: sseAnswer([
            '{"candidates": [{"content": {"role": "model", "parts": [{"text": "Hel"}]},' +
                ' "index": 0}]}',
            '{"error": {"code": 500, "message": "An internal error has occurred.",' +
                ' "status": "INTERNAL"}}'
        ]),
        "POST /v1beta/models/cut:streamGenerateContent": sseAnswer([
            '{"candidates": [{"content": {"role": "model", "parts": [{"text": "Hel"}]},' +
                ' "index": 0}]}'
        ]),
        "POST /v1beta/models/odd:streamGenerateContent": sseAnswer(['[1, 2]']),
        "POST /v1beta/models/two:streamGenerateContent": sseAnswer([
            '{"candidates": [{"content": {"parts": [{"text": "a"}]}, "index": 0},' +
                ' {"content": {"parts": [{"text": "b"}]}, "index": 1}]}'
        ])
    });
    def c as Client init fakeClient($f);
    # an error after the reply began: the deck's error, its status from the event
    def s as Stream init openStream($c, addUserText(newRequest("gemini-3.8-flash"), "x"));
    def first as Chunk init next($s);
    testing.assertEqual($first.text, "Hel");
    try {
        next($first.stream);
        missed("an error event");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini");
        def g as GeminiError init $e;
        testing.assertEqual($g.status, 500);
        testing.assertEqual($g.googleStatus, "INTERNAL");
        testing.assertContains($g.message, "(in the stream, HTTP 500 INTERNAL)");
    }
    # a stream that ends without a finish reason did not end the reply
    try {
        streamed($c, addUserText(newRequest("cut"), "x"));
        missed("a cut stream");
    } catch (e) {
        testing.assertEqual($e.kind, "closed");
        testing.assertContains($e.message, "ended before the reply did");
    }
    for (def m in ["odd", "two"]) {
        try {
            streamed($c, addUserText(newRequest($m), "x"));
            missed("a malformed event");
        } catch (e) {
            testing.assertEqual($e.kind, "gemini");
        }
    }
    # nothing streamed is sent again
    testing.assertEqual(len(stopFake($f)), 4);
}

func testStreamCapsAndRefusals() {
    def long as list of string init [];
    for (def i in 0..120) {
        $long[] = '{"candidates": [{"content": {"role": "model", "parts": [{"text": "' +
            strings.replicate("x", 1000) + '"}]}, "index": 0}]}';
    }
    def f as Fake init startFake({STREAM_PATH: sseAnswer($long)});
    # the client's maxBytes caps the whole stream
    try {
        streamed(
            withMaxBytes(fakeClient($f), 65536),
            addUserText(newRequest("gemini-3.8-flash"), "x"));
        missed("a stream over the cap");
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
    }
    stopFake($f);
    # refused before anything is sent
    def plain as Client init withBaseUrl(client(KEY), "http://gemini.example.org");
    try {
        openStream($plain, addUserText(newRequest("gemini-3.8-flash"), "x"));
        missed("plain http");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini");
        testing.assertContains($e.message, "plain http");
    }
    def two as json.Value init withConfig(
        addUserText(newRequest("gemini-3.8-flash"), "x"),
        "candidateCount",
        json.decode("2"));
    try {
        openStream($plain, $two);
        missed("two candidates");
    } catch (e) {
        testing.assertContains($e.message, "one candidate");
    }
    # the reply only once done
    def g as Fake init startFake({STREAM_PATH: sseAnswer(STREAMED)});
    def s as Stream init openStream(
        fakeClient($g),
        addUserText(newRequest("gemini-3.8-flash"), "x"));
    try {
        streamReply($s);
        missed("a reply before the end");
    } catch (e) {
        testing.assertContains($e.message, "not done");
    }
    closeStream($s);
    closeStream($s);
    stopFake($g);
}

func testStreamDroppedConnections() {
    # refused at first (not sent): tried again
    def probe as net.Listener init net.listen("127.0.0.1:0");
    def address as string init net.address($probe);
    net.close($probe);
    def body as string init "data: " +
        '{"candidates": [{"content": {"parts": [{"text": "late"}]}, "finishReason": "STOP",' +
        ' "index": 0}]}' +
        "\n\n";
    def full as string init "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n" +
        "Connection: close\r\n\r\n" +
        $body;
    def late as task of int init spawn {
        return serveLate($address, $full);
    };
    def s as Stream init streamed(
        withBaseUrl(withBackoff(client(KEY), 600), "http://" + $address),
        addUserText(newRequest("gemini-3.8-flash"), "x"));
    testing.assertEqual(text(streamReply($s)), "late");
    testing.assertEqual(task.wait($late), 1);
    # closed before any byte, the request sent: not sent again
    def shut as RawFake init startRawFake(["", $full]);
    try {
        openStream(
            withBaseUrl(withBackoff(client(KEY), 0), $shut.base),
            addUserText(newRequest("gemini-3.8-flash"), "x"));
        missed("a closed connection");
    } catch (e) {
        testing.assertEqual($e.kind, "net");
    }
    testing.assertEqual(stopRawFake($shut), 1);
}

func testJsonSchemaTool() {
    def schema as json.Value init json.decode(
        '{"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"],' +
            ' "additionalProperties": false}');
    def d as json.Value init jsonSchemaTool("getWeather", "The weather now.", $schema);
    testing.assertEqual(
        json.encode($d),
        '{"name":"getWeather","description":"The weather now.",' +
            '"parametersJsonSchema":{"type":"object","properties":{"city":{"type":"string"}},' +
            '"required":["city"],"additionalProperties":false}}');
    testing.assertFalse(json.has($d, "/parameters"));
    def req as json.Value init addTool(newRequest("gemini-3.8-flash"), $d);
    testing.assertEqual(json.asString($req, "/tools/0/functionDeclarations/0/name"), "getWeather");
    try {
        jsonSchemaTool("getWeather", "x", json.decode("null"));
        missed("a null schema");
    } catch (e) {
        testing.assertEqual($e.kind, "gemini");
    }
    try {
        jsonSchemaTool("get weather", "x", $schema);
        missed("a bad name");
    } catch (e) {
        testing.assertContains($e.message, "function name");
    }
}

func testStreamNullErrorIsNoError() {
    def f as Fake init startFake({
        "POST /v1beta/models/m:streamGenerateContent": sseAnswer([
            '{"error":null,"candidates":[{"content":{"parts":[{"text":"hi"}]},' +
                '"finishReason":"STOP"}]}'
        ])
    });
    def last as Stream init streamed(fakeClient($f), addUserText(newRequest("m"), "x"));
    testing.assertEqual(text(streamReply($last)), "hi");
    stopFake($f);
}

func testStreamBadEventsStayInKind() {
    def big as string init "99999999999999999999999";
    for (def bad in [
        "oops " + KEY,
        '{"error":{"code":' + $big + ',"message":"m"}}',
        '{"candidates":[{"index":' + $big + ',"finishReason":"STOP"}]}'
    ]) {
        def f as Fake init startFake({
            "POST /v1beta/models/m:streamGenerateContent": sseAnswer([$bad])
        });
        try {
            streamed(fakeClient($f), addUserText(newRequest("m"), "x"));
            missed($bad);
        } catch (e) {
            testing.assertEqual($e.kind, "gemini");
            testing.assertFalse(strings.contains($e.message, KEY));
        }
        stopFake($f);
    }
}

# The pieces come out in order, whatever their number, and stay few: each event
# copies the list.
func testStreamedPieces() {
    def parts as list of string init [];
    def want as list of string init [];
    testing.assertEqual(joined($parts), "");
    for (def i in 0..1000) {
        def piece as string init convert.toString($i) + ",";
        $parts = grown(grown($parts, $piece), "");
        $want[] = $piece;
        testing.assertTrue(len($parts) <= 10);
        if ($i % 37 == 0) {
            testing.assertEqual(joined($parts), strings.join($want, ""));
        }
    }
    testing.assertEqual(joined($parts), strings.join($want, ""));
}
