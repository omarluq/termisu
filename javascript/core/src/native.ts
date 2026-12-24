import { dlopen, suffix } from "bun:ffi";
import { existsSync, readFileSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { ABI_VERSION, STRUCT_LAYOUT_SIGNATURE } from "./constants";
import { detectTarget, nativePackageByTarget, type PlatformTarget } from "./platform";

const SYMBOLS = {
  termisu_abi_version: { args: [], returns: "u32" },
  termisu_layout_signature: { args: [], returns: "u64" },
  termisu_create: { args: ["u8"], returns: "u64" },
  termisu_destroy: { args: ["u64"], returns: "i32" },
  termisu_close: { args: ["u64"], returns: "i32" },

  termisu_size: { args: ["u64", "ptr"], returns: "i32" },
  termisu_set_sync_updates: { args: ["u64", "u8"], returns: "i32" },
  termisu_sync_updates: { args: ["u64"], returns: "u8" },

  termisu_clear: { args: ["u64"], returns: "i32" },
  termisu_render: { args: ["u64"], returns: "i32" },
  termisu_sync: { args: ["u64"], returns: "i32" },
  termisu_set_cursor: { args: ["u64", "i32", "i32"], returns: "i32" },
  termisu_hide_cursor: { args: ["u64"], returns: "i32" },
  termisu_show_cursor: { args: ["u64"], returns: "i32" },
  termisu_set_cell: { args: ["u64", "i32", "i32", "u32", "ptr"], returns: "i32" },
  termisu_set_cells: { args: ["u64", "ptr", "u64"], returns: "i32" },

  termisu_enable_timer_ms: { args: ["u64", "i32"], returns: "i32" },
  termisu_enable_system_timer_ms: { args: ["u64", "i32"], returns: "i32" },
  termisu_disable_timer: { args: ["u64"], returns: "i32" },
  termisu_enable_mouse: { args: ["u64"], returns: "i32" },
  termisu_disable_mouse: { args: ["u64"], returns: "i32" },
  termisu_enable_enhanced_keyboard: { args: ["u64"], returns: "i32" },
  termisu_disable_enhanced_keyboard: { args: ["u64"], returns: "i32" },
  termisu_enable_bracketed_paste: { args: ["u64"], returns: "i32" },
  termisu_disable_bracketed_paste: { args: ["u64"], returns: "i32" },
  termisu_mouse_enabled: { args: ["u64"], returns: "u8" },
  termisu_enhanced_keyboard: { args: ["u64"], returns: "u8" },
  termisu_bracketed_paste: { args: ["u64"], returns: "u8" },
  termisu_poll_event_v2: { args: ["u64", "i32", "ptr"], returns: "i32" },

  termisu_last_error_length: { args: [], returns: "u64" },
  termisu_last_error_copy: { args: ["ptr", "u64"], returns: "u64" },
  termisu_clear_error: { args: [], returns: "void" },
} as const;

type SymbolMap = {
  [K in keyof typeof SYMBOLS]: (...args: Array<number | bigint>) => number | bigint | undefined;
};

export interface NativeLibrary {
  symbols: SymbolMap;
  close(): void;
  path: string;
}

type NativeResolutionDeps = {
  cwd?: string;
  detectTarget?: () => PlatformTarget | null;
  env?: NodeJS.ProcessEnv;
  fileExists?: (path: string) => boolean;
  moduleUrl?: string;
  readFile?: (path: string) => string;
  resolveModule?: (specifier: string) => string;
};

type NativePackageManifest = {
  library?: string;
};

const MAX_SAFE_INTEGER_BIGINT = BigInt(Number.MAX_SAFE_INTEGER);
const MIN_SAFE_INTEGER_BIGINT = BigInt(Number.MIN_SAFE_INTEGER);

// Native integer symbols consumed as JS numbers must fit the safe-integer range.
function asNumber(value: number | bigint | undefined): number {
  if (value === undefined) {
    throw new Error("Native symbol returned undefined");
  }
  if (typeof value === "number") {
    return value;
  }
  if (value > MAX_SAFE_INTEGER_BIGINT || value < MIN_SAFE_INTEGER_BIGINT) {
    throw new Error(`Native integer ${value} exceeds JS safe integer range`);
  }
  return Number(value);
}

function asBigInt(value: number | bigint | undefined): bigint {
  if (value === undefined) {
    throw new Error("Native symbol returned undefined");
  }
  return typeof value === "bigint" ? value : BigInt(value);
}

function formatHex(value: bigint): string {
  return `0x${value.toString(16).padStart(16, "0")}`;
}

function validateNativeLayout(path: string, symbols: SymbolMap): void {
  const abiVersion = asNumber(symbols.termisu_abi_version());
  if (abiVersion !== ABI_VERSION) {
    throw new Error(
      [
        `Unsupported Termisu ABI version from ${path}.`,
        `Expected ${ABI_VERSION}, got ${abiVersion}.`,
      ].join(" ")
    );
  }

  const nativeSignature = asBigInt(symbols.termisu_layout_signature());
  if (nativeSignature !== STRUCT_LAYOUT_SIGNATURE) {
    throw new Error(
      [
        `Native struct layout mismatch for ${path}.`,
        `Expected ${formatHex(STRUCT_LAYOUT_SIGNATURE)}, got ${formatHex(nativeSignature)}.`,
        "Rebuild native library and JS bindings from the same revision.",
      ].join(" ")
    );
  }
}

export function resolveNativePackageLibraryPath(deps: NativeResolutionDeps = {}): string | null {
  const detectTargetFn = deps.detectTarget ?? detectTarget;
  const fileExists = deps.fileExists ?? existsSync;
  const readFile = deps.readFile ?? ((path: string) => readFileSync(path, "utf8"));
  const resolveModule =
    deps.resolveModule ?? ((specifier: string) => import.meta.resolve(specifier));

  const target = detectTargetFn();
  if (target === null) {
    return null;
  }

  const packageName = nativePackageByTarget[target];
  let manifestPath: string;

  try {
    manifestPath = resolveModule(`${packageName}/manifest`);
  } catch {
    return null;
  }

  const packageDir = dirname(fileURLToPath(manifestPath));
  let manifest: NativePackageManifest;

  try {
    manifest = JSON.parse(readFile(fileURLToPath(manifestPath))) as NativePackageManifest;
  } catch {
    return null;
  }

  if (!manifest.library) {
    return null;
  }

  const candidates = [resolve(join(packageDir, manifest.library))];

  for (const candidate of candidates) {
    if (fileExists(candidate)) {
      return candidate;
    }
  }

  return null;
}

export function resolveLibraryPath(explicit?: string, deps: NativeResolutionDeps = {}): string {
  const env = deps.env ?? process.env;
  const cwd = deps.cwd ?? process.cwd();
  const fileExists = deps.fileExists ?? existsSync;

  if (explicit) return isAbsolute(explicit) ? explicit : resolve(cwd, explicit);

  const envPath = env.TERMISU_LIB_PATH;
  if (envPath) return isAbsolute(envPath) ? envPath : resolve(cwd, envPath);

  const packageLibraryPath = resolveNativePackageLibraryPath(deps);
  if (packageLibraryPath) return packageLibraryPath;

  const moduleDir = dirname(fileURLToPath(deps.moduleUrl ?? import.meta.url));
  const candidates = [
    resolve(join(cwd, "bin", `libtermisu.${suffix}`)),
    resolve(join(cwd, "..", "bin", `libtermisu.${suffix}`)),
    resolve(join(moduleDir, "..", "..", "bin", `libtermisu.${suffix}`)),
  ];

  for (const candidate of candidates) {
    if (fileExists(candidate)) return candidate;
  }

  throw new Error(
    [
      "Could not locate Termisu native library.",
      "Install @termisu/core on a supported target, set TERMISU_LIB_PATH, or pass { libraryPath }.",
      `Checked: ${candidates.join(", ")}`,
    ].join(" ")
  );
}

const cache = new Map<string, NativeLibrary>();

export function loadNative(explicitPath?: string): NativeLibrary {
  const path = resolveLibraryPath(explicitPath);
  const cached = cache.get(path);
  if (cached) return cached;

  const loaded = dlopen(path, SYMBOLS);
  // SAFETY: dlopen binds every entry in SYMBOLS; SymbolMap erases their individual numeric signatures.
  const symbols = loaded.symbols as unknown as SymbolMap;
  try {
    validateNativeLayout(path, symbols);
  } catch (error) {
    loaded.close();
    throw error;
  }

  const close = () => {
    loaded.close();
    cache.delete(path);
  };

  const native: NativeLibrary = {
    symbols,
    close,
    path,
  };

  cache.set(path, native);
  return native;
}

export { ptr } from "bun:ffi";
