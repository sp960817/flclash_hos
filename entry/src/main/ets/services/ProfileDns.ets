// The fragment is decoded before Concord separates the exit from key=value options.
export function dnsExit(server: string): string {
  const hash = server.indexOf('#');
  if (hash < 0) {
    return '';
  }
  try {
    const parts = decodeURIComponent(server.substring(hash + 1)).split('&');
    return parts.filter((p: string) => !p.includes('=')).pop() ?? '';
  } catch (err) {
    return '';
  }
}

export function withExit(server: string, exit: string): string {
  const hash = server.indexOf('#');
  const address = hash < 0 ? server : server.substring(0, hash);
  const params: string[] = [];
  if (hash >= 0) {
    const parts = decodeURIComponent(server.substring(hash + 1)).split('&');
    for (const part of parts) {
      if (part.includes('=')) {
        params.push(encodeURIComponent(part).replace(/%3D/g, '='));
      }
    }
  }
  if (exit !== '') {
    params.push(encodeURIComponent(exit));
  }
  if (params.length === 0) {
    return address;
  }
  const host = /^[a-f0-9:]+$/i.test(address) && address.includes(':') ? '[' + address + ']' : address;
  return host + '#' + params.join('&');
}

export function dnsServers(value: Object | undefined): string[] {
  if (typeof value === 'string') {
    return [value as string];
  }
  return Array.isArray(value) ? (value as string[]).slice() : [];
}

export function renameDns(dns: Record<string, Object>, old: string, name: string): void {
  for (const key of ['nameserver', 'fallback', 'direct-nameserver', 'proxy-server-nameserver', 'nameserver-policy']) {
    const policy = key === 'nameserver-policy';
    const rec = policy ? dns[key] as Record<string, Object> : dns;
    if (!rec) {
      continue;
    }
    for (const field of policy ? Object.keys(rec) : [key]) {
      const list = dnsServers(rec[field]);
      if (list.some((server: string) => dnsExit(server) === old)) {
        rec[field] = list.map((server: string) => dnsExit(server) === old ? withExit(server, name) : server);
      }
    }
  }
}
