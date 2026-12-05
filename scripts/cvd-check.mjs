#!/usr/bin/env node
// Checks that colours stay distinguishable for red-green colour-blind readers.
//
// Each colour (#rrggbb or #rrggbbaa) is alpha-blended onto the card surface,
// simulated for protanopia and deuteranopia (Machado et al. 2009, severity
// 1.0), and compared pairwise by CIELAB ΔE76. Pairs under the threshold are
// flagged; aim for ΔE >= 10 in every vision mode.
//
// Usage: node scripts/cvd-check.mjs [--surface #1a1d27] name=#hex ...
//   node scripts/cvd-check.mjs plain=#1a1d27 stressful=#e8743b33 restored=#5598e733

const THRESHOLD = 10;

const SIMULATIONS = {
  normal: [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
  protan: [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  deutan: [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.01182, 0.04294, 0.968881],
  ],
};

const parseHex = (hex) => {
  const m = /^#([0-9a-f]{6})([0-9a-f]{2})?$/i.exec(hex);
  if (!m) throw new Error(`not a #rrggbb or #rrggbbaa colour: ${hex}`);
  const rgb = [0, 2, 4].map((i) => parseInt(m[1].slice(i, i + 2), 16) / 255);
  return { rgb, alpha: m[2] ? parseInt(m[2], 16) / 255 : 1 };
};

const blend = (hex, surface) => {
  const { rgb, alpha } = parseHex(hex);
  return rgb.map((c, i) => c * alpha + surface[i] * (1 - alpha));
};

const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const fromLinear = (c) => {
  const v = Math.min(1, Math.max(0, c));
  return v <= 0.0031308 ? v * 12.92 : 1.055 * v ** (1 / 2.4) - 0.055;
};
const mul = (m, v) => m.map((row) => row.reduce((sum, x, i) => sum + x * v[i], 0));

const simulate = (rgb, mode) => mul(SIMULATIONS[mode], rgb.map(toLinear)).map(fromLinear);

const toLab = (rgb) => {
  const xyz = mul(
    [[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]],
    rgb.map(toLinear),
  );
  const [fx, fy, fz] = [0.95047, 1, 1.08883]
    .map((white, i) => xyz[i] / white)
    .map((t) => (t > 0.008856 ? Math.cbrt(t) : 7.787 * t + 16 / 116));
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
};

const deltaE = (a, b) => Math.hypot(...a.map((x, i) => x - b[i]));

function main(argv) {
  const surfaceAt = argv.indexOf("--surface");
  const surfaceHex = surfaceAt >= 0 ? argv[surfaceAt + 1] : "#1a1d27";
  const specs = argv.filter((_, i) => surfaceAt < 0 || (i !== surfaceAt && i !== surfaceAt + 1));
  if (specs.length < 2) {
    console.error("usage: node scripts/cvd-check.mjs [--surface #1a1d27] name=#hex name=#hex ...");
    process.exit(2);
  }
  const surface = parseHex(surfaceHex).rgb;
  const colours = specs.map((spec) => {
    const [name, hex] = spec.includes("=") ? spec.split("=") : [spec, spec];
    return { name, rgb: blend(hex, surface) };
  });
  const modes = Object.keys(SIMULATIONS);
  const pairs = colours.flatMap((a, i) => colours.slice(i + 1).map((b) => [a, b]));

  console.log(["pair".padEnd(32), ...modes.map((m) => m.padStart(7))].join(""));
  const failures = pairs.filter(([a, b]) => {
    const scores = modes.map((m) => deltaE(toLab(simulate(a.rgb, m)), toLab(simulate(b.rgb, m))));
    const cells = scores.map((s) => `${s < THRESHOLD ? "*" : " "}${s.toFixed(1)}`.padStart(7));
    console.log([`${a.name} vs ${b.name}`.padEnd(32), ...cells].join(""));
    return scores.some((s) => s < THRESHOLD);
  });
  console.log(failures.length === 0 ? `\nall pairs >= ${THRESHOLD}` : `\n* below ${THRESHOLD}: ${failures.length} pair(s)`);
  process.exit(failures.length === 0 ? 0 : 1);
}

main(process.argv.slice(2));
