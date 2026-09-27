import { copyFile } from 'node:fs/promises';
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

// Publish the runtime with the Swift package; consuming apps do not need Node.
await copyFile("dist/agent.js", "../Packages/AgentSDK/Sources/AgentClient/Resources/agent.js");
