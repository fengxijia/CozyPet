import { mkdir, copyFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
const source = new URL('../../Pet_app/Pet_app/PetGifs/', import.meta.url);
const dest = new URL('../public/pets/', import.meta.url);
await mkdir(dest, { recursive: true });
for (const name of await readdir(source)) {
  if (/^(doro|taffy)-.*\.gif$/.test(name)) await copyFile(new URL(name, source), new URL(name, dest));
}
console.log(`Synced existing character GIFs to ${fileURLToPath(dest)}`);
