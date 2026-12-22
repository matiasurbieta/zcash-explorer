// Loaded only by the page the explorer answers while hammered (Plugs.Shed):
// find n such that SHA-256 of "<challenge>:<n>" starts with `bits` zero bits,
// keep "<challenge>:<n>" as the pass cookie, and load the page again.
(async () => {
  const { c, bits, age } = document.currentScript.dataset;
  const text = new TextEncoder();

  for (let n = 0; ; n++) {
    const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", text.encode(`${c}:${n}`)));
    let zeros = 0;
    for (const byte of hash) {
      zeros += byte ? Math.clz32(byte) - 24 : 8;
      if (byte) break;
    }
    if (zeros >= +bits) {
      document.cookie = `zx_pow=${c}:${n}; path=/; max-age=${age}; samesite=lax; secure`;
      location.reload();
      return;
    }
  }
})();
