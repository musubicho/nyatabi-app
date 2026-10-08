import { readdir, readFile } from 'node:fs/promises';
import { join } from 'node:path';

export async function licenseText(dir) {
  const file = (await readdir(dir).catch(() => [])).find((name) => /^(licen[cs]e|copying)(-[\w.]+)?(\.(md|txt))?$/i.test(name));
  return file ? (await readFile(join(dir, file), 'utf8')).trim() : null;
}

export function detectLicense(text) {
  if (/Apache License/i.test(text)) return 'Apache-2.0';
  if (/Permission is hereby granted, free of charge/i.test(text)) return 'MIT';
  if (/Permission to use, copy, modify, and\/or distribute/i.test(text)) return 'ISC';
  if (/Redistribution and use in source and binary forms/i.test(text)) return 'BSD';
  return null;
}

export function repositoryURL(value) {
  const url = (typeof value === 'string' ? value : value?.url)?.replace(/^git\+/, '').replace(/\.git$/, '');
  if (!url) return null;
  if (/^github:/.test(url)) return url.replace(/^github:/, 'https://github.com/');
  if (/^git@github\.com:/.test(url)) return url.replace(/^git@github\.com:/, 'https://github.com/');
  if (/^[\w.-]+\/[\w.-]+$/.test(url)) return `https://github.com/${url}`;
  return url.replace(/^git:\/\//, 'https://').replace(/^https:\/\/[^@/]+@/, 'https://');
}

export function mitText(holder) {
  return `MIT License

Copyright (c) ${holder}

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.`;
}
