import crypto from 'node:crypto';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);

const BUNDLES = [
  {
    name: 'score-rendering',
    entry: 'native-macos/Resources/Player/score-rendering-entry.ts',
    outfile: 'native-macos/Resources/Player/score-rendering.bundle.js',
    rawAr: true,
    rebuildHint: 'node native-macos/tools/build_score_rendering_bundle.mjs',
  },
  {
    name: 'guitar-audio',
    entry: 'native-macos/Resources/Player/guitar-audio-entry.ts',
    outfile: 'native-macos/Resources/Player/guitar-audio.bundle.js',
    rawAr: false,
    rebuildHint: 'node native-macos/tools/build_guitar_audio_bundle.mjs',
  },
  {
    name: 'ibe',
    entry: 'native-macos/Resources/Player/ibe-entry.ts',
    outfile: 'native-macos/Resources/Player/ibe.bundle.js',
    rawAr: true,
  },
  {
    name: 'practice-runtime',
    entry: 'native-macos/Resources/Player/practice-runtime-entry.ts',
    outfile: 'native-macos/Resources/Player/practice-runtime.bundle.js',
    rawAr: false,
  },
  {
    name: 'studio-runtime',
    entry: 'native-macos/Resources/Studio/studio-runtime-entry.ts',
    outfile: 'native-macos/Resources/Studio/studio-runtime.bundle.js',
    rawAr: true,
  },
];

function parseArgs(argv) {
  let jsonOutput = false;
  const selected = new Set();
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--json') {
      jsonOutput = true;
    } else if (arg === '--bundle' && i + 1 < argv.length) {
      selected.add(argv[++i]);
    } else if (arg.startsWith('--bundle=')) {
      selected.add(arg.slice('--bundle='.length));
    } else if (arg === '--help' || arg === '-h') {
      console.log(
        'Usage: node native-macos/tools/check_bundle_freshness.mjs [--bundle <name>] [--json]\n' +
        `Bundles: ${BUNDLES.map((b) => b.name).join(', ')}`,
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  const targets = selected.size > 0
    ? BUNDLES.filter((bundle) => selected.has(bundle.name))
    : BUNDLES;
  if (targets.length === 0) {
    throw new Error(`No matching bundles for: ${[...selected].join(', ')}`);
  }
  return { jsonOutput, targets };
}

function sha256(bytes) {
  return crypto.createHash('sha256').update(bytes).digest('hex');
}

function resolveModules() {
  const candidates = [
    path.join(root, 'node_modules'),
    path.join(root, 'native-macos/.build/studio-bundle-tooling-20261024-a/node_modules'),
  ];
  const modules = candidates.find(
    (directory) =>
      fs.existsSync(path.join(directory, 'esbuild/lib/main.js')) &&
      fs.existsSync(path.join(directory, '@coderline/alphatab/package.json')),
  );
  if (!modules) {
    throw new Error('Local esbuild and @coderline/alphatab are required; run npm ci first.');
  }
  return modules;
}

async function checkBundle(bundle, esbuild, modules) {
  const diskPath = path.join(root, bundle.outfile);
  if (!fs.existsSync(diskPath)) {
    return { name: bundle.name, outfile: bundle.outfile, status: 'missing', error: 'Committed bundle file does not exist' };
  }

  const plugins = bundle.rawAr
    ? [
        {
          name: 'local-ar-text',
          setup(build) {
            build.onResolve({ filter: /ar\.es\.js\?raw$/ }, (args) => ({
              path: path.resolve(args.resolveDir, args.path.slice(0, -4)),
              namespace: 'raw-text',
            }));
            build.onLoad({ filter: /.*/, namespace: 'raw-text' }, (args) => ({
              contents: `export default ${JSON.stringify(fs.readFileSync(args.path, 'utf8'))};`,
              loader: 'js',
            }));
          },
        },
      ]
    : [];

  try {
    const result = await esbuild.build({
      absWorkingDir: root,
      entryPoints: [bundle.entry],
      write: false,
      bundle: true,
      format: 'iife',
      platform: 'browser',
      target: 'es2020',
      legalComments: 'inline',
      keepNames: true,
      minify: false,
      nodePaths: [modules],
      logLevel: 'silent',
      plugins,
    });
    const builtBytes = result.outputFiles[0].contents;
    const diskBytes = fs.readFileSync(diskPath);
    const builtSha256 = sha256(builtBytes);
    const diskSha256 = sha256(diskBytes);
    const fresh = Buffer.compare(builtBytes, diskBytes) === 0;
    return {
      name: bundle.name,
      outfile: bundle.outfile,
      status: fresh ? 'fresh' : 'stale',
      builtBytes: builtBytes.length,
      diskBytes: diskBytes.length,
      builtSha256,
      diskSha256,
      ...(bundle.rebuildHint ? { rebuildHint: bundle.rebuildHint } : {}),
    };
  } catch (error) {
    return {
      name: bundle.name,
      outfile: bundle.outfile,
      status: 'build_error',
      error: error instanceof Error ? error.message : String(error),
    };
  }
}

async function main() {
  const { jsonOutput, targets } = parseArgs(process.argv.slice(2));
  const modules = resolveModules();
  const esbuild = require(path.join(modules, 'esbuild/lib/main.js'));

  const results = [];
  for (const bundle of targets) {
    results.push(await checkBundle(bundle, esbuild, modules));
  }

  const ok = results.every((entry) => entry.status === 'fresh');
  if (jsonOutput) {
    console.log(JSON.stringify({ ok, results }, null, 2));
  } else {
    for (const entry of results) {
      if (entry.status === 'fresh') {
        console.log(`FRESH       ${entry.name} (${entry.outfile}, ${entry.diskBytes} bytes)`);
      } else if (entry.status === 'stale') {
        console.error(
          `STALE       ${entry.name} (${entry.outfile}): disk=${entry.diskSha256.slice(0, 12)} built=${entry.builtSha256.slice(0, 12)}` +
            (entry.rebuildHint ? ` — rebuild with: ${entry.rebuildHint}` : ''),
        );
      } else {
        console.error(`BUILD_ERROR ${entry.name} (${entry.outfile}): ${entry.error}`);
      }
    }
  }
  if (!ok) process.exit(1);
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exit(1);
});
