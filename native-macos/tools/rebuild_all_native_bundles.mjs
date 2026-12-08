import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);
const candidates = [
  path.join(root, 'node_modules'),
  path.join(root, 'native-macos/.build/studio-bundle-tooling-20261024-a/node_modules'),
];
const modules = candidates.find(directory =>
  fs.existsSync(path.join(directory, 'esbuild/lib/main.js')) &&
  fs.existsSync(path.join(directory, '@coderline/alphatab/package.json')));
if (!modules) {
  throw new Error('Local esbuild and @coderline/alphatab are required; this script does not install dependencies.');
}

const alphaTabPackage = JSON.parse(fs.readFileSync(path.join(modules, '@coderline/alphatab/package.json'), 'utf8'));
if (alphaTabPackage.version !== '1.8.4') {
  throw new Error(`Expected original AlphaTab 1.8.4, found ${alphaTabPackage.version}`);
}

const esbuild = require(path.join(modules, 'esbuild/lib/main.js'));

const rawArPlugin = {
  name: 'local-ar-text',
  setup(build) {
    build.onResolve({ filter: /ar\.es\.js\?raw$/ }, args => {
      const resolved = path.resolve(args.resolveDir, args.path.slice(0, -4));
      return {
        path: path.relative(root, resolved).split(path.sep).join('/'),
        namespace: 'raw-text',
      };
    });
    build.onLoad({ filter: /.*/, namespace: 'raw-text' }, args => ({
      contents: `export default ${JSON.stringify(fs.readFileSync(path.resolve(root, args.path), 'utf8'))};`,
      loader: 'js',
    }));
  },
};

const bundles = [
  {
    name: 'ibe',
    entry: 'native-macos/Resources/Player/ibe-entry.ts',
    outfile: 'native-macos/Resources/Player/ibe.bundle.js',
  },
  {
    name: 'practice-runtime',
    entry: 'native-macos/Resources/Player/practice-runtime-entry.ts',
    outfile: 'native-macos/Resources/Player/practice-runtime.bundle.js',
  },
  {
    name: 'guitar-audio',
    entry: 'native-macos/Resources/Player/guitar-audio-entry.ts',
    outfile: 'native-macos/Resources/Player/guitar-audio.bundle.js',
  },
  {
    name: 'score-rendering',
    entry: 'native-macos/Resources/Player/score-rendering-entry.ts',
    outfile: 'native-macos/Resources/Player/score-rendering.bundle.js',
    writeScoreRenderingManifest: true,
  },
  {
    name: 'studio-runtime',
    entry: 'native-macos/Resources/Studio/studio-runtime-entry.ts',
    outfile: 'native-macos/Resources/Studio/studio-runtime.bundle.js',
  },
];

const digest = filename => crypto.createHash('sha256').update(fs.readFileSync(filename)).digest('hex');
const buildDirectory = path.join(root, 'native-macos/.build');
const summary = [];

for (const target of bundles) {
  const result = await esbuild.build({
    absWorkingDir: root,
    entryPoints: [target.entry],
    outfile: target.outfile,
    bundle: true,
    format: 'iife',
    platform: 'browser',
    target: 'es2020',
    legalComments: 'inline',
    // Original renderer patches identify AlphaTab factories by constructor.name.
    keepNames: true,
    minify: false,
    nodePaths: [modules],
    plugins: [rawArPlugin],
    metafile: true,
  });

  const outPath = path.join(root, target.outfile);
  const outputSha256 = digest(outPath);
  const outputBytes = fs.statSync(outPath).size;

  if (target.writeScoreRenderingManifest) {
    const manifest = {
      esbuildVersion: esbuild.version,
      alphaTabVersion: alphaTabPackage.version,
      entry: target.entry,
      outfile: target.outfile,
      options: { format: 'iife', platform: 'browser', target: 'es2020', keepNames: true, minify: false },
      inputs: Object.fromEntries(Object.keys(result.metafile.inputs).map(filename => [
        filename, digest(path.resolve(root, filename.replace(/^raw-text:/, ''))),
      ])),
      outputSha256,
      outputBytes,
    };
    fs.mkdirSync(buildDirectory, { recursive: true });
    fs.writeFileSync(path.join(buildDirectory, 'score-rendering-metafile.json'), JSON.stringify(result.metafile, null, 2) + '\n');
    fs.writeFileSync(path.join(buildDirectory, 'score-rendering-build.json'), JSON.stringify(manifest, null, 2) + '\n');
  }

  summary.push({
    name: target.name,
    entry: target.entry,
    outfile: target.outfile,
    outputBytes,
    outputSha256,
  });
}

console.log(JSON.stringify({
  esbuildVersion: esbuild.version,
  alphaTabVersion: alphaTabPackage.version,
  bundles: summary,
}, null, 2));
