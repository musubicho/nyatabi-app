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
    name: 'AccountingAgent',
    file: 'dist/agent.js',
    minify: true,
    codeSplitting: false,
  },
});
