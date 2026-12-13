// node json-from-reply.js <reply-file> <key>
//
// Prints, as compact JSON, the first JSON object in a model reply that has
// <key> at its top level, and exits 1 when there is none. A reply may wrap its
// object in prose or a code fence; this finds it without guessing at either.
'use strict';
const fs = require('fs');

const [file, key] = process.argv.slice(2);
if (!file || !key) {
  process.stderr.write('usage: node json-from-reply.js <reply-file> <key>\n');
  process.exit(2);
}
const text = fs.readFileSync(file, 'utf8');

// The end of the balanced {...} that starts at i, honouring strings, or -1.
function balancedEnd(i) {
  let depth = 0;
  let inStr = false;
  let esc = false;
  for (let j = i; j < text.length; j++) {
    const c = text[j];
    if (inStr) {
      if (esc) esc = false;
      else if (c === '\\') esc = true;
      else if (c === '"') inStr = false;
    } else if (c === '"') inStr = true;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return j;
  }
  return -1;
}

for (let i = text.indexOf('{'); i !== -1; i = text.indexOf('{', i + 1)) {
  const end = balancedEnd(i);
  if (end === -1) continue;
  let obj;
  try {
    obj = JSON.parse(text.slice(i, end + 1));
  } catch (e) {
    continue;
  }
  if (obj && typeof obj === 'object' && !Array.isArray(obj) && Object.prototype.hasOwnProperty.call(obj, key)) {
    process.stdout.write(JSON.stringify(obj) + '\n');
    process.exit(0);
  }
}
process.exit(1);
