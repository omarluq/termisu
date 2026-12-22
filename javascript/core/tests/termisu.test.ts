import { describe, expect, it } from "bun:test";

import { Attribute, attrs } from "../src/attribute";
import { Color } from "../src/color";
import { STRUCT, Status } from "../src/constants";
import { TermisuError } from "../src/errors";
import { Termisu } from "../src/termisu";
import type { CellOp } from "../src/types";

type NativeValue = number | bigint | undefined;
type SymbolFn = (...args: Array<number | bigint>) => NativeValue;

type TestScratch = {
  bytes: Uint8Array;
  view: DataView;
  pointer: number;
};

type TestTermisu = {
  size(): { width: number; height: number };
  clear(): void;
  render(): void;
  sync(): void;
  setSyncUpdates(enabled: boolean): void;
  syncUpdates(): boolean;
  setCell(x: number, y: number, char: string | number, style?: unknown): void;
  setCells(ops: ReadonlyArray<CellOp>): void;
  setCursor(x: number, y: number): void;
  hideCursor(): void;
  showCursor(): void;
  enableTimer(intervalMs: number): void;
  enableSystemTimer(intervalMs: number): void;
  disableTimer(): void;
  enableMouse(): void;
  disableMouse(): void;
  enableEnhancedKeyboard(): void;
  disableEnhancedKeyboard(): void;
  enableBracketedPaste(): void;
  disableBracketedPaste(): void;
  mouseEnabled(): boolean;
  enhancedKeyboard(): boolean;
  bracketedPaste(): boolean;
  pollEvent(timeoutMs?: number): unknown;
  close(): void;
  destroy(): void;
  clearError(): void;
  native: {
    symbols: Record<string, SymbolFn>;
    close: () => void;
    path: string;
  };
  handle: bigint;
  styleScratch: TestScratch | null;
  eventScratch: TestScratch | null;
  cellOpsScratch: TestScratch | null;
  getLastError: () => string;
};

interface MockTermisu {
  termisu: TestTermisu;
  calls: Array<{ name: string; args: Array<number | bigint> }>;
}

function buildMockTermisu(
  overrides: Partial<Record<string, SymbolFn>> = {},
  startHandle: bigint = 1n
): MockTermisu {
  const calls: Array<{ name: string; args: Array<number | bigint> }> = [];
  const base: Record<string, SymbolFn> = {
    termisu_destroy: () => Status.Ok,
    termisu_close: () => Status.Ok,
    termisu_size: () => Status.Ok,
    termisu_set_sync_updates: () => Status.Ok,
    termisu_sync_updates: () => 1,
    termisu_clear: () => Status.Ok,
    termisu_render: () => Status.Ok,
    termisu_sync: () => Status.Ok,
    termisu_set_cursor: () => Status.Ok,
    termisu_hide_cursor: () => Status.Ok,
    termisu_show_cursor: () => Status.Ok,
    termisu_set_cell: () => Status.Ok,
    termisu_set_cells: () => Status.Ok,
    termisu_enable_timer_ms: () => Status.Ok,
    termisu_enable_system_timer_ms: () => Status.Ok,
    termisu_disable_timer: () => Status.Ok,
    termisu_enable_mouse: () => Status.Ok,
    termisu_disable_mouse: () => Status.Ok,
    termisu_enable_enhanced_keyboard: () => Status.Ok,
    termisu_disable_enhanced_keyboard: () => Status.Ok,
    termisu_enable_bracketed_paste: () => Status.Ok,
    termisu_disable_bracketed_paste: () => Status.Ok,
    termisu_mouse_enabled: () => 1,
    termisu_enhanced_keyboard: () => 0,
    termisu_bracketed_paste: () => 1,
    termisu_poll_event_v2: () => Status.Ok,
    termisu_last_error_length: () => 0n,
    termisu_last_error_copy: () => 0n,
    termisu_clear_error: () => undefined,
  };

  const symbols: Record<string, SymbolFn> = {};
  for (const [name, impl] of Object.entries(base)) {
    symbols[name] = (...args: Array<number | bigint>) => {
      calls.push({ name, args });
      const override = overrides[name];
      return (override ?? impl)(...args);
    };
  }

  const termisu = Object.create(Termisu.prototype) as unknown as TestTermisu;
  termisu.native = { symbols, close: () => undefined, path: "mock" };
  termisu.handle = startHandle;
  termisu.getLastError = () => "mock native failure";

  return { termisu, calls };
}

describe("Termisu wrapper behavior", () => {
  it("routes lifecycle and render operations through native symbols", () => {
    const { termisu, calls } = buildMockTermisu();

    termisu.clear();
    termisu.render();
    termisu.sync();
    termisu.hideCursor();
    termisu.showCursor();
    termisu.enableMouse();
    termisu.disableMouse();
    termisu.enableEnhancedKeyboard();
    termisu.disableEnhancedKeyboard();
    termisu.enableBracketedPaste();
    termisu.disableBracketedPaste();
    termisu.close();

    const names = calls.map((entry) => entry.name);
    expect(names).toContain("termisu_clear");
    expect(names).toContain("termisu_render");
    expect(names).toContain("termisu_sync");
    expect(names).toContain("termisu_hide_cursor");
    expect(names).toContain("termisu_show_cursor");
    expect(names).toContain("termisu_enable_mouse");
    expect(names).toContain("termisu_disable_mouse");
    expect(names).toContain("termisu_enable_enhanced_keyboard");
    expect(names).toContain("termisu_disable_enhanced_keyboard");
    expect(names).toContain("termisu_enable_bracketed_paste");
    expect(names).toContain("termisu_disable_bracketed_paste");
    expect(names).toContain("termisu_close");
  });

  it("decodes the u8 input-mode queries as booleans", () => {
    // with_mode suspends and restores these on the Crystal side, so a caller that
    // shadows the state locally drifts; asking is the only reliable read.
    const { termisu, calls } = buildMockTermisu();

    expect(termisu.mouseEnabled()).toBe(true);
    expect(termisu.enhancedKeyboard()).toBe(false);
    expect(termisu.bracketedPaste()).toBe(true);

    const names = calls.map((entry) => entry.name);
    expect(names).toContain("termisu_mouse_enabled");
    expect(names).toContain("termisu_enhanced_keyboard");
    expect(names).toContain("termisu_bracketed_paste");
  });

  it("converts boolean sync update values and reads back bool state", () => {
    const { termisu, calls } = buildMockTermisu({
      termisu_sync_updates: () => 0,
    });

    termisu.setSyncUpdates(false);
    termisu.setSyncUpdates(true);

    const syncCalls = calls.filter((entry) => entry.name === "termisu_set_sync_updates");
    expect(syncCalls).toHaveLength(2);
    expect(syncCalls[0]?.args).toEqual([1n, 0]);
    expect(syncCalls[1]?.args).toEqual([1n, 1]);
    expect(termisu.syncUpdates()).toBe(false);
  });

  it("reads size and forwards cursor coordinates", () => {
    const { termisu, calls } = buildMockTermisu();

    expect(termisu.size()).toEqual({ width: 0, height: 0 });
    termisu.setCursor(12, 4);

    const sizeCall = calls.find((entry) => entry.name === "termisu_size");
    expect(sizeCall).toBeDefined();
    expect(sizeCall?.args[0]).toBe(1n);
    const sizeOutPtr = sizeCall?.args[1];
    if (typeof sizeOutPtr === "bigint") {
      expect(sizeOutPtr !== 0n).toBe(true);
    } else {
      expect(Number(sizeOutPtr ?? 0) !== 0).toBe(true);
    }

    const cursorCall = calls.find((entry) => entry.name === "termisu_set_cursor");
    expect(cursorCall?.args).toEqual([1n, 12, 4]);
  });

  it("passes codepoints and optional style pointers to setCell", () => {
    const { termisu, calls } = buildMockTermisu();
    const smileCodepoint = "🙂".codePointAt(0) ?? 0;

    termisu.setCell(2, 3, "🙂", {
      fg: Color.green,
      bg: Color.default,
      attr: attrs(Attribute.Bold, Attribute.Underline),
    });
    termisu.setCell(4, 5, 65);

    const setCellCalls = calls.filter((entry) => entry.name === "termisu_set_cell");
    expect(setCellCalls).toHaveLength(2);
    expect(setCellCalls[0]?.args[3]).toBe(smileCodepoint);
    const stylePtr = setCellCalls[0]?.args[4];
    expect(typeof stylePtr).toBe("number");
    expect(stylePtr).not.toBe(0);
    expect(setCellCalls[1]?.args[3]).toBe(65);
    expect(setCellCalls[1]?.args[4]).toBe(0);
  });

  it("rejects empty string characters before native call", () => {
    const { termisu, calls } = buildMockTermisu();
    expect(() => termisu.setCell(0, 0, "")).toThrow("Character must not be empty");
    const setCellCalls = calls.filter((entry) => entry.name === "termisu_set_cell");
    expect(setCellCalls).toHaveLength(0);
  });

  it("marshals setCells batches into a single native call", () => {
    const { termisu, calls } = buildMockTermisu();

    termisu.setCells([
      { x: 0, y: 0, char: "A" },
      { x: 1, y: 0, char: 66 },
      { x: 2, y: 0, char: "C" },
      { x: 3, y: 0, char: "D", style: { fg: Color.green, attr: attrs(Attribute.Bold) } },
    ]);

    const batchCalls = calls.filter((entry) => entry.name === "termisu_set_cells");
    expect(batchCalls).toHaveLength(1);
    expect(batchCalls[0]?.args[0]).toBe(1n);
    const opsPtr = batchCalls[0]?.args[1];
    expect(Number(opsPtr ?? 0)).not.toBe(0);
    expect(batchCalls[0]?.args[2]).toBe(4n);
  });

  it("reuses cell op scratch, grows it, and ignores stale capacity", () => {
    const { termisu, calls } = buildMockTermisu();

    termisu.setCells([
      { x: 10, y: 0, char: "A" },
      { x: 20, y: 0, char: "B" },
    ]);
    const initial = termisu.cellOpsScratch;
    if (!initial) throw new Error("expected cell op scratch");
    expect(initial.bytes.byteLength).toBe(2 * STRUCT.cellOp.size);

    termisu.setCells([{ x: 30, y: 1, char: "🙂" }]);
    expect(termisu.cellOpsScratch).toBe(initial);

    termisu.setCells([
      { x: 40, y: 2, char: "D" },
      { x: 50, y: 2, char: "E" },
      { x: 60, y: 2, char: "F" },
    ]);
    const grown = termisu.cellOpsScratch;
    if (!grown) throw new Error("expected grown cell op scratch");
    expect(grown).not.toBe(initial);
    expect(grown.pointer).not.toBe(initial.pointer);
    expect(grown.bytes.byteLength).toBe(3 * STRUCT.cellOp.size);

    termisu.setCells([{ x: 70, y: 3, char: "G" }]);
    expect(termisu.cellOpsScratch).toBe(grown);
    expect(grown.view.getInt32(STRUCT.cellOp.size + STRUCT.cellOp.x, true)).toBe(50);

    const batchCalls = calls.filter((entry) => entry.name === "termisu_set_cells");
    expect(batchCalls.map((entry) => entry.args[1])).toEqual([
      initial.pointer,
      initial.pointer,
      grown.pointer,
      grown.pointer,
    ]);
    expect(batchCalls.map((entry) => entry.args[2])).toEqual([2n, 1n, 3n, 1n]);
  });

  it("skips allocation and the native call for empty setCells batches", () => {
    const { termisu, calls } = buildMockTermisu();

    termisu.setCells([]);

    expect(termisu.cellOpsScratch).toBeFalsy();
    const batchCalls = calls.filter((entry) => entry.name === "termisu_set_cells");
    expect(batchCalls).toHaveLength(0);
  });

  it("does not call native code when setCells marshalling fails", () => {
    const { termisu, calls } = buildMockTermisu();

    expect(() =>
      termisu.setCells([
        { x: 0, y: 0, char: "A" },
        { x: 1, y: 0, char: "" },
      ])
    ).toThrow("Character must not be empty");
    expect(calls.filter((entry) => entry.name === "termisu_set_cells")).toHaveLength(0);
  });

  it("checks a destroyed handle before validating setCells input", () => {
    const { termisu, calls } = buildMockTermisu({}, 0n);

    let thrown: unknown;
    try {
      termisu.setCells([{ x: 0, y: 0, char: "" }]);
    } catch (error) {
      thrown = error;
    }

    expect(thrown).toBeInstanceOf(TermisuError);
    expect((thrown as TermisuError).status).toBe(Status.InvalidHandle);
    expect(calls).toHaveLength(0);
    expect(termisu.cellOpsScratch).toBeFalsy();
  });

  it("throws TermisuError when setCells reports a rejected batch", () => {
    const { termisu } = buildMockTermisu({
      termisu_set_cells: () => Status.Rejected,
    });

    expect(() => termisu.setCells([{ x: 0, y: 0, char: "A" }])).toThrow(TermisuError);
  });

  it("returns null for timeout and none events in pollEvent", () => {
    const timeout = buildMockTermisu({
      termisu_poll_event_v2: () => Status.Timeout,
    }).termisu;
    expect(timeout.pollEvent(0)).toBeNull();

    const okNone = buildMockTermisu().termisu;
    expect(okNone.pollEvent(0)).toBeNull();
  });

  it("throws TermisuError and preserves scratch when destroy fails", () => {
    const { termisu } = buildMockTermisu({
      termisu_destroy: () => Status.InvalidHandle,
    });
    termisu.setCells([{ x: 0, y: 0, char: "A" }]);
    const scratch = termisu.cellOpsScratch;

    expect(() => termisu.destroy()).toThrow(TermisuError);
    expect(termisu.handle).toBe(1n);
    expect(termisu.cellOpsScratch).toBe(scratch);
  });

  it("releases marshalling scratch after successful destroy", () => {
    const { termisu } = buildMockTermisu();
    termisu.setCell(0, 0, "A", { fg: Color.green });
    termisu.setCells([{ x: 0, y: 0, char: "A" }]);
    termisu.pollEvent(0);
    expect(termisu.styleScratch).toBeTruthy();
    expect(termisu.cellOpsScratch).toBeTruthy();
    expect(termisu.eventScratch).toBeTruthy();

    termisu.destroy();

    expect(termisu.handle).toBe(0n);
    expect(termisu.styleScratch).toBeNull();
    expect(termisu.cellOpsScratch).toBeNull();
    expect(termisu.eventScratch).toBeNull();
    expect(() => termisu.clear()).toThrow(TermisuError);
  });

  it("forwards timer toggles and clearError", () => {
    const { termisu, calls } = buildMockTermisu();

    termisu.enableTimer(16);
    termisu.enableSystemTimer(16);
    termisu.disableTimer();
    termisu.clearError();

    const names = calls.map((entry) => entry.name);
    expect(names).toContain("termisu_enable_timer_ms");
    expect(names).toContain("termisu_enable_system_timer_ms");
    expect(names).toContain("termisu_disable_timer");
    expect(names).toContain("termisu_clear_error");
  });

  it("raises TermisuError when a status call fails", () => {
    const { termisu } = buildMockTermisu({
      termisu_render: () => Status.InvalidArgument,
    });

    expect(() => termisu.render()).toThrow(TermisuError);
  });

  it("rejects operations on a closed handle before calling native symbols", () => {
    const { termisu, calls } = buildMockTermisu({}, 0n);

    expect(() => termisu.close()).toThrow(TermisuError);
    expect(() => termisu.setCursor(1, 1)).toThrow(TermisuError);
    expect(() => termisu.enableTimer(16)).toThrow(TermisuError);

    expect(calls).toHaveLength(0);
  });
});
