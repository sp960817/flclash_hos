import { fileIo as fs } from '@kit.CoreFileKit';

/** Concord appends /proxies/<hash> or /rules/<hash> to Recipe.providers. */
export function providerDirectory(filesDir: string, id: string): string {
  if (filesDir === '' || id === '') {
    return '';
  }
  // Restored IDs need not be UUIDs. Keep each ID in a single path component.
  const key: string = encodeURIComponent(id).replace(/\./g, '%2E');
  const root: string = filesDir + '/profiles/providers/' + key;
  for (const kind of ['proxies', 'rules']) {
    const path: string = root + '/' + kind;
    try {
      if (!fs.accessSync(path)) {
        fs.mkdirSync(path, true);
      }
    } catch (err) {
      // Another process may have created it. Keep confinement even on I/O
      // failure so the core cannot fall back to paths supplied by a profile.
      console.warn('Provider directory setup: ' + String(err));
    }
  }
  return root;
}
