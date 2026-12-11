// Run from a Terminal with Full Disk Access; logs names and ZIP signatures only.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const root = path.join(os.homedir(), 'Library/Group Containers/K36BKF7T3D.group.com.apple.configurator');
const log = path.join(os.tmpdir(), 'appcatch-configurator-watch.jsonl');
function record(event, name) {
  const file = path.join(root, name);
  try {
    const stat = fs.lstatSync(file);
    if (!stat.isFile()) return;
    const fd = fs.openSync(file, 'r');
    const bytes = Buffer.alloc(4);
    try { fs.readSync(fd, bytes, 0, 4, 0); } finally { fs.closeSync(fd); }
    const line = JSON.stringify({time:new Date().toISOString(), event, name, size:stat.size, signature:bytes.toString('hex')});
    fs.appendFileSync(log, line + '\n');
    console.log(line);
  } catch (error) {
    if (!['ENOENT', 'ENOTDIR'].includes(error.code)) console.error(error.message);
  }
}
const watcher = fs.watch(root, {recursive:true}, (event, name) => { if(name) record(event, String(name)); });
function scan(dir = '') {
  for (const entry of fs.readdirSync(path.join(root, dir), {withFileTypes:true})) {
    const name = path.join(dir, entry.name);
    if (entry.isDirectory()) scan(name);
    else record('initial', name);
  }
}
scan();
console.log(`Watching Configurator; log: ${log}. Press Ctrl-C to stop.`);
process.on('SIGINT', () => { watcher.close(); process.exit(0); });
