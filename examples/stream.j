#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.29.0

/**
 * Stream an answer as it is generated, thought summaries in brackets, then
 * show the finish reason and token counts of the whole reply:
 *
 *   GEMINI_API_KEY=... jennifer run examples/stream.j "Write a haiku about rain."
 *
 * GEMINI_MODEL picks another model (default gemini-3.8-flash).
 *
 * GEMINI_BASE_URL points it at a proxy serving the same API.
 */

use io;
use json;
use os;

import "../src/gemini.j" as gemini;

if (not os.hasEnv("GEMINI_API_KEY") or len(os.ARGS) < 2) {
    io.printf("usage: GEMINI_API_KEY=... jennifer run examples/stream.j PROMPT\n");
    exit 0;
}
def model as string init "gemini-3.8-flash";
if (os.hasEnv("GEMINI_MODEL")) {
    $model = os.getEnv("GEMINI_MODEL");
}
def c as gemini.Client init gemini.client(os.getEnv("GEMINI_API_KEY"));
if (os.hasEnv("GEMINI_BASE_URL")) {
    $c = gemini.withBaseUrl($c, os.getEnv("GEMINI_BASE_URL"));
}
def req as json.Value init gemini.withThoughts(
    gemini.addUserText(gemini.newRequest($model), os.ARGS[1]),
    true);
def s as gemini.Stream init gemini.openStream($c, $req);
while (true) {
    def ch as gemini.Chunk init gemini.next($s);
    $s = $ch.stream;
    if ($ch.done) {
        break;
    }
    if ($ch.thoughts != "") {
        io.printf("[%s]", $ch.thoughts);
    }
    io.printf("%s", $ch.text);
}
def reply as json.Value init gemini.streamReply($s);
if (gemini.blockReason($reply) != "") {
    io.printf("\nblocked: %s\n", gemini.blockReason($reply));
    exit 1;
}
def u as gemini.Usage init gemini.usage($reply);
io.printf(
    "\n\n(%s; %d prompt, %d thinking, %d answer tokens)\n",
    gemini.finishReason($reply),
    $u.inputTokens,
    $u.reasoningTokens,
    $u.outputTokens);
