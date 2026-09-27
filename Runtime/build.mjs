import { copyFile, mkdir } from 'node:fs/promises';
import { dirname } from 'node:path';
import { build } from 'rolldown';

await build({
  input: 'src/jsc.ts',
  platform: 'browser',
  transform: {
    target: 'es2022',
    define: { 'process.env.NODE_ENV': '"production"' },
  },
  output: {
    format: 'iife',
    name: 'MusubichoAgent',
    file: 'dist/agent.js',
    minify: true,
    codeSplitting: false,
  },
});

const published = "../Packages/AgentSDK/Sources/AgentClient/Resources/agent.js";
await mkdir(dirname(published), { recursive: true });
await copyFile("dist/agent.js", published);
