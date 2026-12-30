import { expect, it } from "vitest";
import { parseCues } from "./source.ts";

it("reads SRT", () => expect(parseCues("1\r\n00:00:01,500 --> 00:00:03,000\r\nHello\r\n<i>there</i>\r\n\r\n2\r\n00:01:00,000 --> 00:01:02,000\r\nBye")).toEqual([{ start: 1.5, end: 3, text: "Hello\n<i>there</i>" }, { start: 60, end: 62, text: "Bye" }]));
it("reads WebVTT with settings, short times and notes", () => expect(parseCues("WEBVTT\n\nNOTE hi\n\n00:01.000 --> 00:02.000 line:0%\nUp top")).toEqual([{ start: 1, end: 2, text: "Up top" }]));
it("reads ASS, dropping styling and keeping commas", () => expect(parseCues("[Script Info]\nTitle: x\n\n[Events]\nDialogue: 0,0:00:01.00,0:00:02.50,Default,,0,0,0,,{\\an8}Well, yes\\NReally")).toEqual([{ start: 1, end: 2.5, text: "Well, yes\nReally" }]));
it("ignores anything else", () => expect(parseCues('{"MediaContainer":{}}')).toEqual([]));
