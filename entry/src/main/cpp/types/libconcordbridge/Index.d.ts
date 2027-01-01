/**
 * Native bridge to the Concord core (libconcord.so, Rust cdylib built for
 * aarch64-unknown-linux-ohos by scripts/build-concord-ohos.sh).
 *
 * All functions are synchronous. When libconcord.so was not built into the app
 * (FLCLASH_HAVE_CONCORD undefined) every call behaves as "core unavailable"
 * and lastError() explains why.
 */
export const profile: (input: string) => Promise<string>;
export const startCore: () => number;
export const isCoreRunning: () => boolean;
export const listenStart: (path: string, token: string) => number;
export const ownsListener: () => boolean;
export const listenStop: () => void;
export const adoptFd: (fd: number) => string;
export const setProtectCallback: (cb: (fd: number, requestId: number) => void) => number;
export const finishProtect: (requestId: number, ok: boolean) => void;
export const protectFailures: (timeoutsOnly: boolean) => number;
export const fdSample: () => number[];
export const clearProtectCallback: () => void;
export const bridgeVersion: () => string;
export const lastError: () => string;
