// Pure completion engine. All offsets use the same UTF-16 units as TextArea.
type Fields = Record<string, Schema>;

interface Schema {
  kind: string;
  fields: Fields;
  variants: Record<string, Fields>;
  entry?: Schema;
  values: string[];
}

function scalar(kind: string = '', values: string[] = []): Schema {
  return { kind: kind, fields: {}, variants: {}, values: values };
}

function entries(kind: string, entry: Schema): Schema {
  return { kind: kind, fields: {}, variants: {}, entry: entry, values: [] };
}

function mapping(fields: Fields, variants: Record<string, Fields> = {}): Schema {
  return { kind: 'map', fields: fields, variants: variants, values: [] };
}

// FlClash v0.9.7 clash_schema.dart, restricted to Concord t0/t1 as in the editor.
const strSchema: Schema = scalar();
const boolSchema: Schema = scalar('', ["true","false"]);
const strListSchema: Schema = entries("list", strSchema);
const listenerUserDictSchema: Schema = entries("dict", strSchema);
const nameserverSchema: Schema = entries("list", scalar('', ["https://dns.alidns.com/dns-query","https://doh.pub/dns-query","https://dns.google/dns-query","https://cloudflare-dns.com/dns-query","tls://dns.alidns.com","tls://1.1.1.1","quic://dns.adguard-dns.com","223.5.5.5","119.29.29.29","8.8.8.8","1.1.1.1","system","dhcp://en0"]));
const dnsSchema: Schema = mapping({
  "enable": boolSchema,
  "listen": scalar('', ["0.0.0.0:1053"]),
  "listen-routing-mark": strSchema,
  "ipv6": boolSchema,
  "ipv6-timeout": strSchema,
  "prefer-h3": boolSchema,
  "cache-algorithm": scalar('', ["lru","arc"]),
  "cache-max-size": strSchema,
  "use-hosts": boolSchema,
  "use-system-hosts": boolSchema,
  "respect-rules": boolSchema,
  "enhanced-mode": scalar('', ["normal","fake-ip","redir-host"]),
  "fake-ip-range": scalar('', ["198.18.0.1/16"]),
  "fake-ip-range6": strSchema,
  "fake-ip-filter": strListSchema,
  "fake-ip-filter-mode": scalar('', ["blacklist","whitelist","rule"]),
  "fake-ip-ttl": strSchema,
  "default-nameserver": nameserverSchema,
  "nameserver": nameserverSchema,
  "fallback": nameserverSchema,
  "fallback-lazy-query": boolSchema,
  "proxy-server-nameserver": nameserverSchema,
  "direct-nameserver": nameserverSchema,
  "direct-nameserver-follow-policy": boolSchema,
  "nameserver-policy": entries("dict", nameserverSchema),
  "proxy-server-nameserver-policy": entries("dict", nameserverSchema),
  "fallback-filter": mapping({
    "geoip": boolSchema,
    "geoip-code": scalar('', ["CN"]),
    "geosite": strListSchema,
    "ipcidr": strListSchema,
    "domain": strListSchema
  })
});
const tunSchema: Schema = mapping({
  "enable": boolSchema,
  "device": strSchema,
  "dns-hijack": entries("list", scalar('', ["any:53","tcp://any:53"])),
  "auto-route": boolSchema,
  "auto-redirect": boolSchema,
  "auto-detect-interface": boolSchema,
  "strict-route": boolSchema,
  "mtu": strSchema,
  "gso": boolSchema,
  "udp-timeout": strSchema,
  "disable-icmp-forwarding": boolSchema,
  "route-address": strListSchema,
  "route-exclude-address": strListSchema,
  "route-address-set": entries("list", scalar("ruleProvider")),
  "route-exclude-address-set": entries("list", scalar("ruleProvider")),
  "include-interface": strListSchema,
  "exclude-interface": strListSchema,
  "include-uid": strListSchema,
  "exclude-uid": strListSchema,
  "inet4-route-address": strListSchema,
  "inet6-route-address": strListSchema,
  "inet4-route-exclude-address": strListSchema,
  "inet6-route-exclude-address": strListSchema,
  "auto-redirect-input-mark": strSchema,
  "auto-redirect-output-mark": strSchema,
  "auto-redirect-iproute2-fallback-rule-index": strSchema,
  "exclude-src-port": strListSchema,
  "exclude-dst-port": strListSchema,
  "include-mac-address": strListSchema,
  "exclude-mac-address": strListSchema,
  "congestion-controller": scalar('', ["cubic","reno","bbr"])
});
const sniffPortsSchema: Schema = mapping({
  "ports": strListSchema,
  "override-destination": boolSchema
});
const snifferSchema: Schema = mapping({
  "enable": boolSchema,
  "force-dns-mapping": boolSchema,
  "parse-pure-ip": boolSchema,
  "override-destination": boolSchema,
  "sniff": mapping({
    "HTTP": sniffPortsSchema,
    "TLS": sniffPortsSchema,
    "QUIC": sniffPortsSchema
  }),
  "force-domain": strListSchema,
  "skip-domain": strListSchema,
  "skip-src-address": strListSchema,
  "skip-dst-address": strListSchema
});
const outboundSchema: Schema = scalar("outbound");
const ntpSchema: Schema = mapping({
  "enable": boolSchema,
  "write-to-system": boolSchema,
  "server": scalar('', ["time.apple.com","ntp.aliyun.com"]),
  "port": strSchema,
  "interval": strSchema,
  "dialer-proxy": outboundSchema
});
const meshSchema: Schema = mapping({
  "tailscale": mapping({
    "enable": boolSchema,
    "hostname": strSchema,
    "auth-key": strSchema,
    "control-url": strSchema,
    "state-dir": strSchema,
    "ephemeral": boolSchema,
    "accept-routes": boolSchema,
    "exit-node": strSchema,
    "exit-node-allow-lan-access": boolSchema,
    "dialer-proxy": outboundSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema
  })
});
const listenerUsersSchema: Schema = entries("list", mapping({
  "username": strSchema,
  "password": strSchema
}));
const fallbackLimitSchema: Schema = mapping({
  "after-bytes": strSchema,
  "bytes-per-sec": strSchema,
  "burst-bytes-per-sec": strSchema
});
const realityConfigSchema: Schema = mapping({
  "dest": strSchema,
  "private-key": strSchema,
  "short-id": strListSchema,
  "server-names": strListSchema,
  "max-time-difference": strSchema,
  "proxy": outboundSchema,
  "limit-fallback-upload": fallbackLimitSchema,
  "limit-fallback-download": fallbackLimitSchema
});
const muxOptionSchema: Schema = mapping({
  "padding": boolSchema,
  "brutal": mapping({
    "enabled": boolSchema,
    "up": strSchema,
    "down": strSchema
  })
});
const shadowTlsHandshakeSchema: Schema = mapping({
  "dest": strSchema,
  "proxy": outboundSchema
});
const snellV6ModeSchema: Schema = scalar('', ["default","unshaped","unsafe-raw"]);
const tlsMirrorTimeSchema: Schema = mapping({
  "base-nanoseconds": strSchema,
  "uniform-random-multiplier-nanoseconds": strSchema
});
const mkcpConfigSchema: Schema = mapping({
  "enable": boolSchema,
  "mtu": strSchema,
  "tti": strSchema,
  "uplink-capacity": strSchema,
  "downlink-capacity": strSchema,
  "congestion": boolSchema,
  "write-buffer": strSchema,
  "read-buffer": strSchema,
  "seed": strSchema,
  "header": scalar('', ["none","srtp","utp","wechat-video","dtls","wireguard"])
});
const xhttpPlacementSchema: Schema = scalar('', ["path","query","header","cookie"]);
const bbrProfileSchema: Schema = scalar('', ["conservative","standard","aggressive"]);
const congestionControllerSchema: Schema = scalar('', ["bbr","cubic","new_reno","bbr_meta_v1","bbr_meta_v2"]);
const sudokuHttpMaskModeSchema: Schema = scalar('', ["legacy","stream","poll","auto","ws"]);
const listenerSchema: Schema = mapping({
  "name": strSchema,
  "type": scalar('', ["mixed","socks","http","redir","tproxy","tun","tunnel","shadowsocks","vmess","vless","trojan","tuic","hysteria2","anytls","mieru","snell","hysteria2-realm","shadowquic","sudoku","trusttunnel"]),
  "port": strSchema,
  "listen": strSchema,
  "routing-mark": strSchema,
  "rule": scalar("subRule"),
  "proxy": outboundSchema
}, {
  "mixed": {
    "users": listenerUsersSchema,
    "udp": boolSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "reality-config": realityConfigSchema
  },
  "socks": {
    "users": listenerUsersSchema,
    "udp": boolSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "reality-config": realityConfigSchema
  },
  "http": {
    "users": listenerUsersSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "reality-config": realityConfigSchema
  },
  "redir": {

  },
  "tproxy": {
    "udp": boolSchema
  },
  "tun": {
    "inet4-address": strListSchema,
    "stack": strSchema,
    "device": strSchema,
    "dns-hijack": entries("list", scalar('', ["any:53","tcp://any:53"])),
    "auto-route": boolSchema,
    "auto-redirect": boolSchema,
    "auto-detect-interface": boolSchema,
    "strict-route": boolSchema,
    "mtu": strSchema,
    "gso": boolSchema,
    "gso-max-size": strSchema,
    "udp-timeout": strSchema,
    "endpoint-independent-nat": boolSchema,
    "disable-icmp-forwarding": boolSchema,
    "iproute2-table-index": strSchema,
    "iproute2-rule-index": strSchema,
    "route-address": strListSchema,
    "route-exclude-address": strListSchema,
    "route-address-set": entries("list", scalar("ruleProvider")),
    "route-exclude-address-set": entries("list", scalar("ruleProvider")),
    "include-interface": strListSchema,
    "exclude-interface": strListSchema,
    "include-uid": strListSchema,
    "include-uid-range": strListSchema,
    "exclude-uid": strListSchema,
    "exclude-uid-range": strListSchema,
    "include-android-user": strListSchema,
    "include-package": strListSchema,
    "exclude-package": strListSchema,
    "inet6-address": strListSchema,
    "inet4-route-address": strListSchema,
    "inet6-route-address": strListSchema,
    "inet4-route-exclude-address": strListSchema,
    "inet6-route-exclude-address": strListSchema,
    "loopback-address": strListSchema,
    "auto-redirect-input-mark": strSchema,
    "auto-redirect-output-mark": strSchema,
    "auto-redirect-iproute2-fallback-rule-index": strSchema,
    "exclude-src-port": strListSchema,
    "exclude-src-port-range": strListSchema,
    "exclude-dst-port": strListSchema,
    "exclude-dst-port-range": strListSchema,
    "include-mac-address": strListSchema,
    "exclude-mac-address": strListSchema,
    "icmp-timeout": strSchema,
    "congestion-controller": scalar('', ["cubic","reno","bbr"]),
    "file-descriptor": strSchema,
    "recvmsgx": boolSchema,
    "sendmsgx": boolSchema
  },
  "tunnel": {
    "network": entries("list", scalar('', ["tcp","udp"])),
    "target": strSchema
  },
  "shadowsocks": {
    "password": strSchema,
    "cipher": scalar('', ["aes-128-gcm","aes-192-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305","2022-blake3-aes-128-gcm","2022-blake3-aes-256-gcm","2022-blake3-chacha20-poly1305","aes-128-ctr","aes-192-ctr","aes-256-ctr","aes-128-cfb","aes-192-cfb","aes-256-cfb","rc4-md5","chacha20-ietf","xchacha20","chacha20","none"]),
    "users": listenerUserDictSchema,
    "udp": boolSchema,
    "mux-option": muxOptionSchema,
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "simple-obfs": mapping({
      "enable": boolSchema,
      "mode": scalar('', ["http","tls"])
    }),
    "kcp-tun": mapping({
      "enable": boolSchema,
      "mode": scalar('', ["normal","fast","fast2","fast3"]),
      "key": strSchema,
      "crypt": scalar('', ["aes","aes-128","aes-192","aes-128-gcm","salsa20","blowfish","twofish","cast5","3des","tea","xtea","xor","none","null"]),
      "conn": strSchema,
      "autoexpire": strSchema,
      "scavengettl": strSchema,
      "mtu": strSchema,
      "ratelimit": strSchema,
      "sndwnd": strSchema,
      "rcvwnd": strSchema,
      "datashard": strSchema,
      "parityshard": strSchema,
      "dscp": strSchema,
      "nocomp": boolSchema,
      "acknodelay": boolSchema,
      "nodelay": strSchema,
      "interval": strSchema,
      "resend": strSchema,
      "nc": strSchema,
      "sockbuf": strSchema,
      "smuxver": scalar('', ["1","2"]),
      "smuxbuf": strSchema,
      "framesize": strSchema,
      "streambuf": strSchema,
      "keepalive": strSchema
    })
  },
  "snell": {
    "psk": strSchema,
    "version": scalar('', ["1","2","3","4","5","6"]),
    "mode": snellV6ModeSchema,
    "udp": boolSchema,
    "obfs-opts": mapping({
      "mode": scalar('', ["http","tls"]),
      "host": strSchema
    }),
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    })
  },
  "vmess": {
    "users": entries("list", mapping({
      "username": strSchema,
      "uuid": strSchema,
      "alterId": strSchema
    })),
    "ws-path": strSchema,
    "grpc-service-name": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "reality-config": realityConfigSchema,
    "mux-option": muxOptionSchema,
    "tlsmirror-config": mapping({
      "primary-key": strSchema,
      "dest": strSchema,
      "proxy": outboundSchema,
      "explicit-nonce-ciphersuites": strListSchema,
      "defer-instance-derived-write-time": tlsMirrorTimeSchema,
      "transport-layer-padding": mapping({
        "enabled": boolSchema
      }),
      "connection-enrolment": mapping({
        "primary-ingress-outbound": strSchema,
        "primary-egress-outbound": strSchema
      }),
      "sequence-watermarking-enabled": boolSchema
    }),
    "mekya-config": mapping({
      "enable": boolSchema,
      "url": strSchema,
      "h2-pool-size": strSchema,
      "max-write-delay": strSchema,
      "max-request-size": strSchema,
      "polling-interval-initial": strSchema,
      "max-write-size": strSchema,
      "max-write-duration-ms": strSchema,
      "max-simultaneous-write-connection": strSchema,
      "packet-writing-buffer": strSchema,
      "kcp": mkcpConfigSchema
    }),
    "mkcp-config": mkcpConfigSchema
  },
  "vless": {
    "users": entries("list", mapping({
      "username": strSchema,
      "uuid": strSchema,
      "flow": scalar('', ["xtls-rprx-vision"])
    })),
    "decryption": strSchema,
    "allow-insecure": boolSchema,
    "ws-path": strSchema,
    "grpc-service-name": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "reality-config": realityConfigSchema,
    "mux-option": muxOptionSchema,
    "xhttp-config": mapping({
      "path": strSchema,
      "host": strSchema,
      "mode": scalar('', ["auto","packet-up","stream-up","stream-one"]),
      "no-sse-header": boolSchema,
      "x-padding-bytes": strSchema,
      "x-padding-obfs-mode": boolSchema,
      "x-padding-key": strSchema,
      "x-padding-header": strSchema,
      "x-padding-placement": strSchema,
      "x-padding-method": scalar('', ["repeat-x","tokenish"]),
      "uplink-http-method": strSchema,
      "session-placement": xhttpPlacementSchema,
      "session-key": strSchema,
      "seq-placement": xhttpPlacementSchema,
      "seq-key": strSchema,
      "uplink-data-placement": scalar('', ["body","header","cookie"]),
      "uplink-data-key": strSchema,
      "uplink-chunk-size": strSchema,
      "sc-stream-up-server-secs": strSchema,
      "sc-max-buffered-posts": strSchema,
      "sc-max-each-post-bytes": strSchema
    })
  },
  "trojan": {
    "users": listenerUsersSchema,
    "allow-insecure": boolSchema,
    "ws-path": strSchema,
    "grpc-service-name": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "reality-config": realityConfigSchema,
    "mux-option": muxOptionSchema,
    "ss-option": mapping({
      "enabled": boolSchema,
      "method": scalar('', ["aes-128-gcm","aes-192-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305"]),
      "password": strSchema
    })
  },
  "hysteria2": {
    "users": listenerUserDictSchema,
    "obfs": scalar('', ["salamander","gecko"]),
    "obfs-password": strSchema,
    "obfs-min-packet-size": strSchema,
    "obfs-max-packet-size": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "alpn": strListSchema,
    "up": strSchema,
    "down": strSchema,
    "ignore-client-bandwidth": boolSchema,
    "masquerade": strSchema,
    "max-idle-time": strSchema,
    "cwnd": strSchema,
    "bbr-profile": bbrProfileSchema,
    "udp-mtu": strSchema,
    "mux-option": muxOptionSchema,
    "initial-stream-receive-window": strSchema,
    "max-stream-receive-window": strSchema,
    "initial-connection-receive-window": strSchema,
    "max-connection-receive-window": strSchema,
    "realm-opts": mapping({
      "enable": boolSchema,
      "server-url": strSchema,
      "token": strSchema,
      "realm-id": strSchema,
      "stun-servers": strListSchema,
      "sni": strSchema,
      "alpn": strListSchema,
      "fingerprint": strSchema,
      "proxy": outboundSchema,
      "skip-cert-verify": boolSchema,
      "name-cert-verify": strSchema,
      "certificate": strSchema,
      "private-key": strSchema
    })
  },
  "hysteria2-realm": {
    "token": strSchema,
    "max-realms": strSchema,
    "max-realms-per-ip": strSchema,
    "trusted-proxy-header": strSchema,
    "realm-name-pattern": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "alpn": strListSchema
  },
  "tuic": {
    "token": strListSchema,
    "users": listenerUserDictSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "alpn": strListSchema,
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema,
    "max-idle-time": strSchema,
    "authentication-timeout": strSchema,
    "max-udp-relay-packet-size": strSchema,
    "mux-option": muxOptionSchema
  },
  "shadowquic": {
    "users": listenerUsersSchema,
    "jls-upstream": mapping({
      "addr": strSchema,
      "sni": strSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "alpn": strListSchema,
    "quic-versions": entries("list", scalar('', ["v1","v2"])),
    "zero-rtt": boolSchema,
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema,
    "up": strSchema,
    "down": strSchema,
    "ignore-client-bandwidth": boolSchema,
    "max-idle-time": strSchema,
    "max-datagram-frame-size": strSchema,
    "recv-window-conn": strSchema,
    "recv-window": strSchema,
    "disable-mtu-discovery": boolSchema,
    "mux-option": muxOptionSchema
  },
  "anytls": {
    "users": listenerUserDictSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "shadow-tls": mapping({
      "enable": boolSchema,
      "version": scalar('', ["1","2","3"]),
      "password": strSchema,
      "users": entries("list", mapping({
        "name": strSchema,
        "password": strSchema
      })),
      "handshake": shadowTlsHandshakeSchema,
      "handshake-for-server-name": entries("dict", shadowTlsHandshakeSchema),
      "strict-mode": boolSchema,
      "wildcard-sni": scalar('', ["authed","all","off"])
    }),
    "res-tls": mapping({
      "enable": boolSchema,
      "dest": strSchema,
      "password": strSchema,
      "restls-script": strSchema,
      "min-record-len": strSchema,
      "rate-limit": strSchema,
      "proxy": outboundSchema
    }),
    "jls-config": mapping({
      "enable": boolSchema,
      "users": listenerUsersSchema,
      "sni": strSchema,
      "dest": strSchema,
      "alpn": strListSchema,
      "proxy": outboundSchema,
      "rate-limit": strSchema
    }),
    "allow-insecure": boolSchema,
    "padding-scheme": strSchema
  },
  "mieru": {
    "transport": scalar('', ["TCP","UDP"]),
    "users": listenerUserDictSchema,
    "traffic-pattern": strSchema,
    "user-hint-is-mandatory": boolSchema,
    "tcp-idle-timeout": strSchema
  },
  "sudoku": {
    "key": strSchema,
    "aead-method": scalar('', ["aes-128-gcm","chacha20-poly1305","none"]),
    "padding-min": strSchema,
    "padding-max": strSchema,
    "handshake-timeout": strSchema,
    "table-type": scalar('', ["prefer_ascii","prefer_entropy","up_ascii_down_entropy","up_entropy_down_ascii"]),
    "custom-table": strSchema,
    "custom-tables": strListSchema,
    "enable-pure-downlink": boolSchema,
    "disable-http-mask": boolSchema,
    "http-mask-mode": sudokuHttpMaskModeSchema,
    "path-root": strSchema,
    "fallback": strSchema,
    "httpmask": mapping({
      "disable": boolSchema,
      "mode": sudokuHttpMaskModeSchema,
      "path-root": strSchema
    }),
    "mux-option": muxOptionSchema
  },
  "trusttunnel": {
    "users": listenerUsersSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-auth-type": scalar('', ["request","require-any","verify-if-given","require-and-verify"]),
    "client-auth-cert": strSchema,
    "ech-key": strSchema,
    "network": entries("list", scalar('', ["tcp","udp"])),
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema
  }
});
const ipVersionSchema: Schema = scalar('', ["dual","ipv4","ipv6","ipv4-prefer","ipv6-prefer"]);
const clientFingerprintSchema: Schema = scalar('', ["chrome","firefox","safari","ios","android","edge","360","qq","random","chrome120","firefox120","safari16","none"]);
const echSchema: Schema = mapping({
  "enable": boolSchema,
  "config": strSchema,
  "query-server-name": strSchema
});
const smuxSchema: Schema = mapping({
  "enabled": boolSchema,
  "protocol": scalar('', ["smux","yamux","h2mux"]),
  "max-connections": strSchema,
  "min-streams": strSchema,
  "max-streams": strSchema,
  "padding": boolSchema,
  "statistic": boolSchema,
  "only-tcp": boolSchema,
  "brutal-opts": mapping({
    "enabled": boolSchema,
    "up": strSchema,
    "down": strSchema
  })
});
const wsOptsSchema: Schema = mapping({
  "path": strSchema,
  "headers": listenerUserDictSchema,
  "max-early-data": strSchema,
  "early-data-header-name": strSchema,
  "v2ray-http-upgrade": boolSchema,
  "v2ray-http-upgrade-fast-open": boolSchema
});
const headersSchema: Schema = entries("dict", strListSchema);
const httpOptsSchema: Schema = mapping({
  "method": scalar('', ["GET","POST"]),
  "path": strListSchema,
  "headers": headersSchema
});
const h2OptsSchema: Schema = mapping({
  "host": strListSchema,
  "path": strSchema
});
const grpcOptsSchema: Schema = mapping({
  "grpc-service-name": strSchema,
  "grpc-user-agent": strSchema,
  "ping-interval": strSchema,
  "max-connections": strSchema,
  "min-streams": strSchema,
  "max-streams": strSchema
});
const xhttpReuseSchema: Schema = mapping({
  "max-concurrency": strSchema,
  "max-connections": strSchema,
  "c-max-reuse-times": strSchema,
  "h-max-request-times": strSchema,
  "h-max-reusable-secs": strSchema,
  "h-keep-alive-period": strSchema
});
const ipStackSchema: Schema = mapping({
  "congestion-controller": scalar('', ["cubic","reno","bbr"])
});
const proxySchema: Schema = mapping({
  "name": strSchema,
  "type": scalar('', ["ss","ssr","vmess","vless","trojan","anytls","hysteria2","hysteria","tuic","wireguard","socks5","http","snell","ssh","mieru","easytier","shadowquic","gost-relay","masque","openvpn","direct","dns","reject","rematch"])
}, {
  "ss": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "cipher": scalar('', ["aes-128-gcm","aes-192-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305","2022-blake3-aes-128-gcm","2022-blake3-aes-256-gcm","2022-blake3-chacha20-poly1305","aes-128-ctr","aes-192-ctr","aes-256-ctr","aes-128-cfb","aes-192-cfb","aes-256-cfb","rc4-md5","chacha20-ietf","xchacha20","chacha20","none"]),
    "password": strSchema,
    "udp-over-tcp": boolSchema,
    "udp-over-tcp-version": scalar('', ["1","2"]),
    "client-fingerprint": clientFingerprintSchema,
    "plugin": scalar('', ["obfs","v2ray-plugin","gost-plugin","shadow-tls","jls"]),
    "plugin-opts": mapping({
      "mode": scalar('', ["http","tls","websocket"]),
      "host": strSchema,
      "path": strSchema,
      "tls": boolSchema,
      "headers": listenerUserDictSchema,
      "mux": boolSchema,
      "v2ray-http-upgrade": boolSchema,
      "v2ray-http-upgrade-fast-open": boolSchema,
      "alpn": strListSchema,
      "ech-opts": echSchema,
      "skip-cert-verify": boolSchema,
      "name-cert-verify": strSchema,
      "certificate": strSchema,
      "private-key": strSchema,
      "username": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema
    }),
    "smux": smuxSchema
  },
  "ssr": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "cipher": scalar('', ["aes-128-ctr","aes-192-ctr","aes-256-ctr","aes-128-cfb","aes-192-cfb","aes-256-cfb","rc4-md5","chacha20-ietf","xchacha20","chacha20","none"]),
    "password": strSchema,
    "obfs": scalar('', ["plain","http_simple","http_post","random_head","tls1.2_ticket_auth","tls1.2_ticket_fastauth"]),
    "obfs-param": strSchema,
    "protocol": scalar('', ["origin","auth_sha1_v4","auth_aes128_md5","auth_aes128_sha1","auth_chain_a","auth_chain_b"]),
    "protocol-param": strSchema
  },
  "vmess": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "uuid": strSchema,
    "alterId": strSchema,
    "cipher": scalar('', ["auto","none","zero","aes-128-gcm","chacha20-poly1305","aes-128-cfb"]),
    "packet-encoding": scalar('', ["packetaddr","xudp"]),
    "global-padding": boolSchema,
    "authenticated-length": boolSchema,
    "tls": boolSchema,
    "servername": strSchema,
    "client-fingerprint": clientFingerprintSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema,
    "shadow-tls-opts": mapping({
      "host": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema,
      "skip-cert-verify": boolSchema,
      "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
      "certificate": strSchema,
      "private-key": strSchema,
      "name-cert-verify": strSchema
    }),
    "jls-opts": mapping({
      "username": strSchema,
      "password": strSchema
    }),
    "reality-opts": mapping({
      "public-key": strSchema,
      "short-id": strSchema,
      "support-x25519mlkem768": boolSchema
    }),
    "network": scalar('', ["tcp","ws","http","h2","grpc"]),
    "ws-opts": wsOptsSchema,
    "http-opts": httpOptsSchema,
    "h2-opts": h2OptsSchema,
    "grpc-opts": grpcOptsSchema,
    "smux": smuxSchema
  },
  "vless": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "uuid": strSchema,
    "flow": scalar('', ["xtls-rprx-vision"]),
    "encryption": strSchema,
    "packet-encoding": scalar('', ["packetaddr","xudp"]),
    "tls": boolSchema,
    "servername": strSchema,
    "client-fingerprint": clientFingerprintSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema,
    "shadow-tls-opts": mapping({
      "host": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema,
      "skip-cert-verify": boolSchema,
      "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
      "certificate": strSchema,
      "private-key": strSchema,
      "name-cert-verify": strSchema
    }),
    "jls-opts": mapping({
      "username": strSchema,
      "password": strSchema
    }),
    "reality-opts": mapping({
      "public-key": strSchema,
      "short-id": strSchema,
      "support-x25519mlkem768": boolSchema
    }),
    "network": scalar('', ["tcp","ws","http","h2","grpc","xhttp"]),
    "ws-opts": wsOptsSchema,
    "http-opts": httpOptsSchema,
    "h2-opts": h2OptsSchema,
    "grpc-opts": grpcOptsSchema,
    "xhttp-opts": mapping({
      "path": strSchema,
      "host": strSchema,
      "mode": scalar('', ["auto","packet-up","stream-up","stream-one"]),
      "headers": listenerUserDictSchema,
      "no-grpc-header": boolSchema,
      "x-padding-bytes": strSchema,
      "x-padding-obfs-mode": boolSchema,
      "x-padding-key": strSchema,
      "x-padding-header": strSchema,
      "x-padding-placement": scalar('', ["queryInHeader","header","cookie","query"]),
      "x-padding-method": scalar('', ["repeat-x","tokenish"]),
      "uplink-http-method": strSchema,
      "session-placement": xhttpPlacementSchema,
      "session-key": strSchema,
      "session-table": scalar('', ["uuid","number","hex","HEX","alphabet","Alphabet","ALPHABET","base36","BASE36","Base62"]),
      "session-length": strSchema,
      "seq-placement": xhttpPlacementSchema,
      "seq-key": strSchema,
      "uplink-data-placement": scalar('', ["body","header","cookie"]),
      "uplink-data-key": strSchema,
      "uplink-chunk-size": strSchema,
      "sc-max-each-post-bytes": strSchema,
      "sc-min-posts-interval-ms": strSchema,
      "reuse-settings": xhttpReuseSchema,
      "download-settings": mapping({
        "server": strSchema,
        "port": strSchema,
        "path": strSchema,
        "host": strSchema,
        "headers": listenerUserDictSchema,
        "reuse-settings": xhttpReuseSchema,
        "tls": boolSchema,
        "servername": strSchema,
        "client-fingerprint": clientFingerprintSchema,
        "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
        "skip-cert-verify": boolSchema,
        "name-cert-verify": strSchema,
        "fingerprint": strSchema,
        "certificate": strSchema,
        "private-key": strSchema,
        "ech-opts": echSchema,
        "shadow-tls-opts": mapping({
          "host": strSchema,
          "password": strSchema,
          "version": scalar('', ["1","2","3"]),
          "fingerprint": strSchema,
          "skip-cert-verify": boolSchema,
          "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
          "certificate": strSchema,
          "private-key": strSchema,
          "name-cert-verify": strSchema
        }),
        "jls-opts": mapping({
          "username": strSchema,
          "password": strSchema
        }),
        "reality-opts": mapping({
          "public-key": strSchema,
          "short-id": strSchema,
          "support-x25519mlkem768": boolSchema
        })
      })
    }),
    "smux": smuxSchema
  },
  "trojan": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "password": strSchema,
    "ss-opts": mapping({
      "enabled": boolSchema,
      "method": scalar('', ["aes-128-gcm","aes-192-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305"]),
      "password": strSchema
    }),
    "client-fingerprint": clientFingerprintSchema,
    "sni": strSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema,
    "shadow-tls-opts": mapping({
      "host": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema,
      "skip-cert-verify": boolSchema,
      "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
      "certificate": strSchema,
      "private-key": strSchema,
      "name-cert-verify": strSchema
    }),
    "jls-opts": mapping({
      "username": strSchema,
      "password": strSchema
    }),
    "reality-opts": mapping({
      "public-key": strSchema,
      "short-id": strSchema,
      "support-x25519mlkem768": boolSchema
    }),
    "network": scalar('', ["tcp","ws","grpc"]),
    "ws-opts": wsOptsSchema,
    "grpc-opts": grpcOptsSchema,
    "smux": smuxSchema
  },
  "anytls": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "password": strSchema,
    "idle-session-check-interval": strSchema,
    "idle-session-timeout": strSchema,
    "min-idle-session": strSchema,
    "client-metadata": strSchema,
    "disable-reuse": boolSchema,
    "client-fingerprint": clientFingerprintSchema,
    "sni": strSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema,
    "shadow-tls-opts": mapping({
      "host": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema,
      "skip-cert-verify": boolSchema,
      "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
      "certificate": strSchema,
      "private-key": strSchema,
      "name-cert-verify": strSchema
    }),
    "jls-opts": mapping({
      "username": strSchema,
      "password": strSchema
    })
  },
  "hysteria2": {
    "server": strSchema,
    "port": strSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "ports": strSchema,
    "password": strSchema,
    "up": strSchema,
    "down": strSchema,
    "obfs": scalar('', ["salamander","gecko"]),
    "obfs-password": strSchema,
    "obfs-min-packet-size": strSchema,
    "obfs-max-packet-size": strSchema,
    "hop-interval": strSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema,
    "udp-mtu": strSchema,
    "handshake-timeout": strSchema,
    "initial-stream-receive-window": strSchema,
    "max-stream-receive-window": strSchema,
    "initial-connection-receive-window": strSchema,
    "max-connection-receive-window": strSchema,
    "realm-opts": mapping({
      "enable": boolSchema,
      "server-url": strSchema,
      "token": strSchema,
      "realm-id": strSchema,
      "stun-servers": strListSchema,
      "sni": strSchema,
      "alpn": strListSchema,
      "fingerprint": strSchema,
      "skip-cert-verify": boolSchema,
      "name-cert-verify": strSchema,
      "certificate": strSchema,
      "private-key": strSchema
    }),
    "sni": strSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema
  },
  "hysteria": {
    "server": strSchema,
    "port": strSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "ports": strSchema,
    "auth-str": strSchema,
    "auth": strSchema,
    "protocol": scalar('', ["udp","wechat-video","faketcp"]),
    "obfs": strSchema,
    "up": strSchema,
    "down": strSchema,
    "recv-window-conn": strSchema,
    "recv-window": strSchema,
    "disable-mtu-discovery": boolSchema,
    "fast-open": boolSchema,
    "hop-interval": strSchema,
    "sni": strSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema
  },
  "tuic": {
    "server": strSchema,
    "port": strSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "uuid": strSchema,
    "password": strSchema,
    "token": strSchema,
    "ip": strSchema,
    "heartbeat-interval": strSchema,
    "disable-sni": boolSchema,
    "reduce-rtt": boolSchema,
    "request-timeout": strSchema,
    "udp-relay-mode": scalar('', ["native","quic"]),
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "max-udp-relay-packet-size": strSchema,
    "fast-open": boolSchema,
    "max-open-streams": strSchema,
    "cwnd": strSchema,
    "recv-window-conn": strSchema,
    "recv-window": strSchema,
    "disable-mtu-discovery": boolSchema,
    "max-datagram-frame-size": strSchema,
    "udp-over-stream": boolSchema,
    "udp-over-stream-version": scalar('', ["1","2"]),
    "sni": strSchema,
    "alpn": entries("list", scalar('', ["h2","http/1.1","h3"])),
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "ech-opts": echSchema
  },
  "wireguard": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "ip": strSchema,
    "ipv6": strSchema,
    "private-key": strSchema,
    "public-key": strSchema,
    "pre-shared-key": strSchema,
    "reserved": strListSchema,
    "mtu": strSchema,
    "refresh-server-ip-interval": strSchema,
    "ip-stack": ipStackSchema,
    "allowed-ips": strListSchema,
    "persistent-keepalive": strSchema,
    "remote-dns-resolve": boolSchema,
    "dns": strListSchema,
    "peers": entries("list", mapping({
      "server": strSchema,
      "port": strSchema,
      "public-key": strSchema,
      "pre-shared-key": strSchema,
      "reserved": strListSchema,
      "allowed-ips": strListSchema
    })),
    "amnezia-wg-option": mapping({
      "jc": strSchema,
      "jmin": strSchema,
      "jmax": strSchema,
      "s1": strSchema,
      "s2": strSchema,
      "h1": strSchema,
      "h2": strSchema,
      "h3": strSchema,
      "h4": strSchema,
      "version": strSchema,
      "s3": strSchema,
      "s4": strSchema,
      "i1": strSchema,
      "i2": strSchema,
      "i3": strSchema,
      "i4": strSchema,
      "i5": strSchema,
      "header-protection-key": strSchema,
      "content-padding-addition": strSchema,
      "rekey-after-time": strSchema,
      "rekey-timeout": strSchema,
      "reject-after-time": strSchema,
      "keepalive-timeout": strSchema,
      "max-handshake-attempts": strSchema,
      "random-trailers": boolSchema,
      "disable-cookies": boolSchema
    })
  },
  "socks5": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "username": strSchema,
    "password": strSchema,
    "tls": boolSchema,
    "fingerprint": strSchema,
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "certificate": strSchema,
    "private-key": strSchema
  },
  "http": {
    "server": strSchema,
    "port": strSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "username": strSchema,
    "password": strSchema,
    "tls": boolSchema,
    "sni": strSchema,
    "fingerprint": strSchema,
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "headers": listenerUserDictSchema
  },
  "snell": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "psk": strSchema,
    "version": scalar('', ["1","2","3","4","5","6"]),
    "mode": snellV6ModeSchema,
    "userkey": strSchema,
    "reuse": boolSchema,
    "client-fingerprint": clientFingerprintSchema,
    "obfs-opts": mapping({
      "mode": scalar('', ["http","tls","shadow-tls","jls"]),
      "host": strSchema,
      "alpn": strListSchema,
      "skip-cert-verify": boolSchema,
      "name-cert-verify": strSchema,
      "certificate": strSchema,
      "private-key": strSchema,
      "username": strSchema,
      "password": strSchema,
      "version": scalar('', ["1","2","3"]),
      "fingerprint": strSchema
    })
  },
  "ssh": {
    "server": strSchema,
    "port": strSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "username": strSchema,
    "password": strSchema,
    "private-key": strSchema,
    "private-key-passphrase": strSchema,
    "host-key": strListSchema,
    "host-key-algorithms": strListSchema
  },
  "mieru": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "port-range": strSchema,
    "transport": scalar('', ["TCP","UDP"]),
    "username": strSchema,
    "password": strSchema,
    "multiplexing": scalar('', ["MULTIPLEXING_DEFAULT","MULTIPLEXING_OFF","MULTIPLEXING_LOW","MULTIPLEXING_MIDDLE","MULTIPLEXING_HIGH"]),
    "handshake-mode": scalar('', ["HANDSHAKE_DEFAULT","HANDSHAKE_STANDARD","HANDSHAKE_NO_WAIT"]),
    "traffic-pattern": strSchema
  },
  "easytier": {
    "udp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "network-name": strSchema,
    "network-secret": strSchema,
    "hostname": strSchema,
    "ipv4": strSchema,
    "dhcp": boolSchema,
    "peers": strListSchema,
    "listeners": strListSchema,
    "no-listener": boolSchema,
    "mapped-listeners": strListSchema,
    "exit-nodes": strListSchema,
    "proxy-networks": strListSchema,
    "instance-name": strSchema,
    "state-dir": strSchema,
    "accept-dns": boolSchema,
    "enable-exit-node": boolSchema,
    "enable-encryption": boolSchema,
    "encryption-algorithm": strSchema,
    "private-mode": boolSchema,
    "latency-first": boolSchema,
    "disable-p2p": boolSchema,
    "enable-kcp-proxy": boolSchema,
    "disable-kcp-input": boolSchema,
    "enable-quic-proxy": boolSchema,
    "disable-quic-input": boolSchema,
    "mtu": strSchema,
    "tld-dns-zone": strSchema,
    "secure-mode": boolSchema,
    "local-private-key": strSchema,
    "local-public-key": strSchema
  },
  "shadowquic": {
    "server": strSchema,
    "port": strSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "username": strSchema,
    "password": strSchema,
    "sni": strSchema,
    "alpn": strListSchema,
    "quic-versions": entries("list", scalar('', ["v1","v2"])),
    "udp-over-stream": boolSchema,
    "zero-rtt": boolSchema,
    "disable-mtu-discovery": boolSchema,
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema,
    "up": strSchema,
    "down": strSchema,
    "keep-alive-interval": strSchema,
    "recv-window-conn": strSchema,
    "recv-window": strSchema,
    "max-datagram-frame-size": strSchema,
    "max-open-streams": strSchema
  },
  "gost-relay": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "username": strSchema,
    "password": strSchema,
    "forward": boolSchema,
    "mux": boolSchema,
    "tls": boolSchema,
    "sni": strSchema,
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "fingerprint": strSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "client-fingerprint": clientFingerprintSchema
  },
  "masque": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "private-key": strSchema,
    "public-key": strSchema,
    "ip": strSchema,
    "ipv6": strSchema,
    "uri": strSchema,
    "sni": strSchema,
    "skip-cert-verify": boolSchema,
    "network": scalar('', ["h2","h3-l4proxy"]),
    "congestion-controller": congestionControllerSchema,
    "bbr-profile": bbrProfileSchema,
    "cwnd": strSchema,
    "mtu": strSchema,
    "handshake-timeout": strSchema,
    "ip-stack": ipStackSchema,
    "remote-dns-resolve": boolSchema,
    "dns": strListSchema
  },
  "openvpn": {
    "server": strSchema,
    "port": strSchema,
    "udp": boolSchema,
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "dialer-proxy": outboundSchema,
    "proto": scalar('', ["udp","tcp"]),
    "dev": scalar('', ["tun"]),
    "ca": strSchema,
    "cert": strSchema,
    "key": strSchema,
    "tls-auth": strSchema,
    "tls-crypt": strSchema,
    "tls-crypt-v2": strSchema,
    "key-direction": scalar('', ["0","1"]),
    "username": strSchema,
    "password": strSchema,
    "cipher": scalar('', ["AES-128-GCM","AES-192-GCM","AES-256-GCM","AES-128-CBC","AES-192-CBC","AES-256-CBC","CHACHA20-POLY1305"]),
    "data-ciphers": entries("list", scalar('', ["AES-128-GCM","AES-192-GCM","AES-256-GCM","AES-128-CBC","AES-192-CBC","AES-256-CBC","CHACHA20-POLY1305"])),
    "data-ciphers-fallback": scalar('', ["AES-128-GCM","AES-192-GCM","AES-256-GCM","AES-128-CBC","AES-192-CBC","AES-256-CBC","CHACHA20-POLY1305"]),
    "auth": scalar('', ["MD5","SHA1","SHA256","SHA384","SHA512"]),
    "comp-lzo": scalar('', ["yes","adaptive"]),
    "peer-info": listenerUserDictSchema,
    "ping": strSchema,
    "ping-restart": strSchema,
    "tran-window": strSchema,
    "handshake-timeout": strSchema,
    "mtu": strSchema,
    "ip-stack": ipStackSchema,
    "remote-dns-resolve": boolSchema,
    "dns": strListSchema
  },
  "direct": {
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "ip-version": ipVersionSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema
  },
  "dns": {

  },
  "reject": {

  },
  "rematch": {
    "target-rematch-name": strSchema,
    "target-sub-rule": scalar("subRule")
  }
});
const policySchema: Schema = scalar("policy");
const proxyGroupSchema: Schema = mapping({
  "name": strSchema,
  "type": scalar('', ["select","url-test","fallback","load-balance","smart"]),
  "proxies": entries("list", policySchema),
  "use": entries("list", scalar("proxyProvider")),
  "use-position": listenerUserDictSchema,
  "url": scalar('', ["https://www.gstatic.com/generate_204"]),
  "interval": strSchema,
  "lazy": boolSchema,
  "timeout": strSchema,
  "max-failed-times": strSchema,
  "empty-fallback": policySchema,
  "expected-status": strSchema,
  "filter": strSchema,
  "exclude-filter": strSchema,
  "exclude-type": strSchema,
  "disable-udp": boolSchema,
  "hidden": boolSchema,
  "icon": strSchema,
  "include-all": boolSchema,
  "include-all-proxies": boolSchema,
  "include-all-providers": boolSchema
}, {
  "select": {
    "default-selected": policySchema
  },
  "url-test": {
    "tolerance": strSchema
  },
  "smart": {
    "tolerance": strSchema,
    "policy-priority": strSchema
  },
  "load-balance": {
    "strategy": scalar('', ["consistent-hashing","round-robin","sticky-sessions"]),
    "hash-key": scalar('', ["in-user"])
  }
});
const providerTypeSchema: Schema = scalar('', ["http","file","inline"]);
const healthCheckSchema: Schema = mapping({
  "enable": boolSchema,
  "url": scalar('', ["https://www.gstatic.com/generate_204"]),
  "interval": strSchema,
  "timeout": strSchema,
  "lazy": boolSchema,
  "expected-status": strSchema
});
const proxyProviderSchema: Schema = mapping({
  "type": providerTypeSchema,
  "url": strSchema,
  "path": strSchema,
  "interval": strSchema,
  "proxy": outboundSchema,
  "dialer-proxy": outboundSchema,
  "size-limit": strSchema,
  "header": headersSchema,
  "age-secret-key": strSchema,
  "health-check": healthCheckSchema,
  "override": mapping({
    "tfo": boolSchema,
    "mptcp": boolSchema,
    "udp": boolSchema,
    "udp-over-tcp": boolSchema,
    "up": strSchema,
    "down": strSchema,
    "skip-cert-verify": boolSchema,
    "name-cert-verify": strSchema,
    "dialer-proxy": outboundSchema,
    "interface-name": strSchema,
    "routing-mark": strSchema,
    "ip-version": ipVersionSchema,
    "additional-prefix": strSchema,
    "additional-suffix": strSchema,
    "proxy-name": entries("list", mapping({
      "pattern": strSchema,
      "target": strSchema
    })),
    "override-expr": strListSchema
  }),
  "filter": strSchema,
  "exclude-filter": strSchema,
  "exclude-type": strSchema,
  "payload": entries("list", proxySchema)
});
const ruleProviderSchema: Schema = mapping({
  "type": providerTypeSchema,
  "behavior": scalar('', ["domain","ipcidr","classical"]),
  "format": scalar('', ["yaml","text","mrs"]),
  "url": strSchema,
  "path": strSchema,
  "interval": strSchema,
  "proxy": outboundSchema,
  "size-limit": strSchema,
  "header": headersSchema,
  "path-in-bundle": strSchema,
  "payload": entries("list", scalar("rulePayload"))
});
const rulesSchema: Schema = entries("list", scalar("rule"));
const ROOT: Schema = mapping({
  "mixed-port": strSchema,
  "port": strSchema,
  "socks-port": strSchema,
  "redir-port": strSchema,
  "tproxy-port": strSchema,
  "ss-config": strSchema,
  "vmess-config": strSchema,
  "allow-lan": boolSchema,
  "bind-address": scalar('', ["*"]),
  "lan-allowed-ips": strListSchema,
  "lan-disallowed-ips": strListSchema,
  "authentication": strListSchema,
  "skip-auth-prefixes": strListSchema,
  "mode": scalar('', ["rule","global","direct"]),
  "log-level": scalar('', ["debug","info","warning","error","silent"]),
  "ipv6": boolSchema,
  "unified-delay": boolSchema,
  "tcp-concurrent": boolSchema,
  "find-process-mode": scalar('', ["always","strict","off"]),
  "global-ua": strSchema,
  "keep-alive-interval": strSchema,
  "keep-alive-idle": strSchema,
  "disable-keep-alive": boolSchema,
  "interface-name": strSchema,
  "routing-mark": strSchema,
  "etag-support": boolSchema,
  "external-controller": scalar('', ["127.0.0.1:9090"]),
  "external-controller-cors": mapping({
    "allow-origins": strListSchema,
    "allow-private-network": boolSchema
  }),
  "secret": strSchema,
  "external-ui": strSchema,
  "external-ui-name": strSchema,
  "profile": mapping({
    "store-selected": boolSchema,
    "store-fake-ip": boolSchema
  }),
  "geo-auto-update": boolSchema,
  "geo-update-interval": strSchema,
  "geox-url": mapping({
    "geosite": strSchema,
    "mmdb": strSchema,
    "asn": strSchema
  }),
  "hosts": listenerUserDictSchema,
  "tls": mapping({
    "custom-certifactes": strListSchema
  }),
  "experimental": mapping({
    "dialer-ip4p-convert": boolSchema
  }),
  "dns": dnsSchema,
  "tun": tunSchema,
  "sniffer": snifferSchema,
  "ntp": ntpSchema,
  "mesh": meshSchema,
  "listeners": entries("list", listenerSchema),
  "tunnels": entries("list", mapping({
    "network": entries("list", scalar('', ["tcp","udp"])),
    "address": strSchema,
    "target": strSchema,
    "proxy": outboundSchema
  })),
  "tuic-server": mapping({
    "enable": boolSchema,
    "listen": strSchema,
    "token": strListSchema,
    "users": listenerUserDictSchema,
    "certificate": strSchema,
    "private-key": strSchema,
    "alpn": strListSchema,
    "congestion-controller": congestionControllerSchema,
    "cwnd": strSchema,
    "max-idle-time": strSchema,
    "authentication-timeout": strSchema,
    "max-udp-relay-packet-size": strSchema
  }),
  "proxies": entries("list", proxySchema),
  "proxy-groups": entries("list", proxyGroupSchema),
  "proxy-providers": entries("dict", proxyProviderSchema),
  "rule-providers": entries("dict", ruleProviderSchema),
  "rules": rulesSchema,
  "sub-rules": entries("dict", rulesSchema)
});
const RULES: Record<string, string> = {
  "DOMAIN": "example.com",
  "DOMAIN-SUFFIX": "example.com",
  "DOMAIN-KEYWORD": "example",
  "DOMAIN-WILDCARD": "*.example.com",
  "DOMAIN-REGEX": "^.*\\.example\\.com$",
  "GEOSITE": "cn",
  "IP-CIDR": "192.168.0.0/16",
  "IP-CIDR6": "fc00::/7",
  "IP-SUFFIX": "8.8.8.8/24",
  "IP-ASN": "13335",
  "GEOIP": "CN",
  "SRC-GEOIP": "CN",
  "SRC-IP-ASN": "13335",
  "SRC-IP-CIDR": "192.168.1.0/24",
  "SRC-IP-SUFFIX": "192.168.1.1/24",
  "DST-PORT": "443",
  "SRC-PORT": "7777",
  "IN-PORT": "7890",
  "IN-TYPE": "SOCKS/HTTP",
  "IN-USER": "user",
  "IN-NAME": "listener",
  "REMATCH-NAME": "rematch",
  "PROCESS-NAME": "curl",
  "PROCESS-NAME-REGEX": ".*telegram.*",
  "PROCESS-NAME-WILDCARD": "*telegram*",
  "PROCESS-PATH": "/usr/bin/curl",
  "PROCESS-PATH-REGEX": ".*bin/curl",
  "PROCESS-PATH-WILDCARD": "/usr/bin/*",
  "UID": "1001",
  "NETWORK": "udp",
  "DSCP": "4",
  "RULE-SET": "provider",
  "SUB-RULE": "(NETWORK,tcp)",
  "AND": "((DOMAIN,…),(NETWORK,udp))",
  "OR": "((DOMAIN,…),(NETWORK,udp))",
  "NOT": "((DOMAIN,…))",
  "MATCH": ""
};
const PAYLOAD: Record<string, string[]> = {
  "GEOSITE": [
    "cn",
    "geolocation-!cn",
    "geolocation-cn",
    "private",
    "category-ads-all",
    "gfw",
    "google",
    "youtube",
    "github",
    "microsoft",
    "apple",
    "openai",
    "anthropic",
    "telegram",
    "twitter",
    "facebook",
    "netflix",
    "spotify",
    "steam",
    "tiktok",
    "bilibili"
  ],
  "GEOIP": [
    "CN",
    "private",
    "LAN",
    "telegram",
    "google",
    "netflix",
    "facebook",
    "twitter",
    "cloudflare"
  ],
  "SRC-GEOIP": [
    "CN",
    "private",
    "LAN"
  ],
  "NETWORK": [
    "tcp",
    "udp"
  ],
  "IN-TYPE": [
    "HTTP",
    "HTTPS",
    "SOCKS4",
    "SOCKS5",
    "REDIR",
    "TPROXY",
    "TUN",
    "INNER",
    "SOCKS",
    "SHADOWSOCKS",
    "SNELL",
    "VMESS",
    "VLESS",
    "TROJAN",
    "TUNNEL",
    "TUIC",
    "HYSTERIA2",
    "ANYTLS",
    "MIERU",
    "SUDOKU",
    "TRUSTTUNNEL",
    "SHADOWQUIC"
  ]
};

export interface EditorSuggestion {
  label: string;
  detail: string;
  start: number;
  end: number;
  insert: string;
  caret: number;
  score: number;
}

export interface CompletionEdit {
  text: string;
  caret: number;
}

function rank(label: string, typed: string): number {
  const lower = label.toLowerCase();
  const prefix = typed.toLowerCase();
  if (lower.startsWith(prefix)) {
    return 3000 - label.length + (label.startsWith(typed) ? 100 : 0);
  }
  let matched = 0;
  for (let i = 0; i < lower.length; i++) {
    if (i > 0 && (/[-_.]/.test(label[i - 1]) || /[a-z][A-Z]/.test(label.slice(i - 1, i + 1))) &&
      lower.startsWith(prefix, i)) {
      return 2000 - i - label.length;
    }
    if (lower[i] === prefix[matched]) {
      matched++;
    }
  }
  return lower[0] === prefix[0] && matched === prefix.length ? 1000 - label.length : -1;
}

class Candidates {
  text: string;
  pos: number;
  rest: string;
  items: EditorSuggestion[] = [];
  seen: Set<string> = new Set<string>();

  constructor(text: string, pos: number, rest: string) {
    this.text = text;
    this.pos = pos;
    this.rest = rest;
  }

  add(typed: string, label: string, detail: string = '', body: string = '', back: number = 0,
    extra: number = 0): void {
    if (!typed || !label || label.length > 256 || this.seen.has(label)) {
      return;
    }
    this.seen.add(label);
    const score = rank(label, typed);
    if (score < 0) {
      return;
    }
    const insert = body || label;
    const start = this.pos - typed.length - extra;
    if (this.text.slice(start, this.pos) === insert) {
      return;
    }
    this.items.push({ label: label, detail: detail, start: start, end: this.pos, insert: insert,
      caret: start + insert.length - back, score: score });
  }

  plain(typed: string, labels: string[]): void {
    for (const label of labels) {
      this.add(typed, label);
    }
  }

  words(typed: string): void {
    if (typed) {
      this.plain(typed, this.text.match(/[a-zA-Z_$][\w$-]*/g) || []);
    }
  }
}

function keysOf(node: Schema, type: string = ''): Fields {
  const types = Object.keys(node.variants);
  if (types.length === 0) {
    return node.fields;
  }
  const fields: Fields = {};
  for (const key of Object.keys(node.fields)) {
    fields[key] = node.fields[key];
  }
  for (const name of types.includes(type) ? [type] : types) {
    const variant = node.variants[name];
    for (const key of Object.keys(variant)) {
      fields[key] = variant[key];
    }
  }
  return fields;
}

function field(fields: Fields, key: string): Schema | undefined {
  return Object.keys(fields).includes(key) ? fields[key] : undefined;
}

function unquote(value: string): string {
  return value.trim().replace(/^(['"])(.*)\1$/, '$2');
}

// Collect only direct children of naming sections. Nested "proxies" lists
// inside groups must never be mistaken for additional proxy declarations.
function references(c: Candidates, typed: string, kind: string): void {
  const policy = kind === 'policy' || kind === 'outbound';
  const sections = policy ? ['proxies', 'proxy-groups'] :
    [kind === 'proxyProvider' ? 'proxy-providers' : kind === 'ruleProvider' ? 'rule-providers' : 'sub-rules'];
  let active = false;
  let indent = -1;
  let column = -1;
  let name = '';
  let type = '';
  for (const raw of c.text.split('\n')) {
    const hash = raw.search(/\s#/);
    const line = (hash < 0 ? raw : raw.slice(0, hash)).trimEnd();
    const body = line.trimStart();
    if (!body || body.startsWith('#')) {
      continue;
    }
    const depth = line.length - body.length;
    const item = /^-(\s+|$)/.exec(body);
    if (depth === 0 && !item) {
      c.add(typed, name, type);
      name = '';
      type = '';
      indent = -1;
      column = -1;
      active = sections.includes(unquote(body.split(':')[0]));
      continue;
    }
    if (!active) {
      continue;
    }
    if (indent < 0) {
      indent = depth;
    }
    if (!policy) {
      if (depth === indent && body.includes(':')) {
        c.add(typed, unquote(body.split(':')[0]));
      }
      continue;
    }
    let content = body;
    if (item && depth === indent) {
      c.add(typed, name, type);
      name = '';
      type = '';
      column = depth + item[0].length;
      content = body.slice(item[0].length);
    } else if (depth !== column) {
      continue;
    }
    const pair = /(?:^|[{,])\s*['"]?(name|type)['"]?\s*:\s*('[^']*'|"[^"]*"|[^,}]*)/g;
    let match = pair.exec(content);
    while (match !== null) {
      if (match[1] === 'name') {
        name = unquote(match[2]);
      } else {
        type = unquote(match[2]);
      }
      match = pair.exec(content);
    }
  }
  c.add(typed, name, type);
  if (policy) {
    c.plain(typed, ['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE']);
    if (kind === 'outbound') {
      c.add(typed, 'GLOBAL');
    }
  }
}

function rule(c: Candidates, value: string, policy: boolean): void {
  let depth = 0;
  for (let i = 0; i < value.length; i++) {
    const ch = value[i];
    depth += ch === '(' ? 1 : ch === ')' ? -1 : 0;
  }
  if (depth > 0) {
    value = value.slice(value.lastIndexOf('(') + 1);
    policy = false;
  } else if (value.includes(')')) {
    const tail = /^,\s*([^,]+)$/.exec(value.slice(value.lastIndexOf(')') + 1));
    if (policy && tail) {
      references(c, tail[1], /^SUB-RULE,/i.test(value) ? 'subRule' : 'outbound');
    }
    return;
  }
  const parts = value.split(',');
  const type = parts[0].trim().toUpperCase();
  const typed = parts[parts.length - 1].trimStart();
  if (!typed) {
    return;
  }
  if (parts.length === 1) {
    for (const key of Object.keys(RULES)) {
      if (!policy && (key === 'MATCH' || key === 'SUB-RULE')) {
        continue;
      }
      const logical = ['AND', 'OR', 'NOT'].includes(key);
      const suffix = c.rest.startsWith(',') ? '' : logical ? ',(())' : ',';
      c.add(typed, key, RULES[key], key + suffix, logical && suffix ? 2 : 0);
    }
  } else if (policy && (parts.length === 3 || (parts.length === 2 && type === 'MATCH'))) {
    references(c, typed, 'outbound');
  } else if (parts.length === 2 && type === 'RULE-SET') {
    references(c, typed, 'ruleProvider');
  } else if (parts.length === 2 && Object.keys(PAYLOAD).includes(type)) {
    c.plain(typed, PAYLOAD[type]);
  } else if ((parts.length === 3 || parts.length === 4) &&
    ['IP-CIDR', 'IP-CIDR6', 'IP-SUFFIX', 'IP-ASN', 'GEOIP', 'RULE-SET'].includes(type)) {
    c.plain(typed, ['no-resolve', 'src']);
  }
}

function yamlValue(c: Candidates, node: Schema, value: string): void {
  if (node.kind === 'list' && node.entry && value.startsWith('[')) {
    value = value.slice(Math.max(value.lastIndexOf('['), value.lastIndexOf(',')) + 1).trimStart();
    node = node.entry;
  }
  const typed = value.replace(/^['"]/, '');
  if (!typed || ['map', 'list', 'dict'].includes(node.kind)) {
    return;
  }
  if (node.kind === 'rule' || node.kind === 'rulePayload') {
    rule(c, typed, node.kind === 'rule');
  } else if (node.kind) {
    references(c, typed, node.kind);
  } else if (node.values.length) {
    c.plain(typed, node.values);
  } else {
    c.words(typed);
  }
}

function yaml(c: Candidates, before: string): void {
  if (/(^|\s)#/.test(before)) {
    return;
  }
  const lead = /^( *)(- +)?/.exec(before);
  if (!lead) {
    return;
  }
  const column = lead[0].length;
  const typed = before.slice(column);
  const lines = c.text.split('\n');
  const row = c.text.slice(0, c.pos).split('\n').length - 1;
  const path: string[] = lead[2] ? ['-'] : [];
  let depth = lead[1].length;
  let list = !!lead[2];
  const siblings = new Map<string, string>();
  // Walk back through successively shallower keys. Sequence indicators
  // contribute a separate step, including YAML's indentless sequences.
  for (let i = row - 1; i >= 0 && (depth > 0 || list || column === 0); i--) {
    // Bound work per line even with huge whitespace or base64 scalars.
    const line = /^( *)(- +)?([^ :#][^:#]*):(?:\s+(.*))?$/.exec(lines[i].slice(0, 1024).trimEnd());
    if (!line) {
      continue;
    }
    const indent = line[1].length;
    const col = indent + (line[2] || '').length;
    const key = unquote(line[3]);
    if (col === column && path.length === 0) {
      siblings.set(key, unquote((line[4] || '').split(' #')[0]));
    }
    if (col < depth || (list && col === depth && !line[2])) {
      path.unshift(key);
      depth = col;
      list = false;
    }
    if (line[2] && indent < depth) {
      path.unshift('-');
      depth = indent;
      list = true;
    }
    if (depth === 0 && !list && path.length > 0) {
      break;
    }
  }
  let node: Schema | undefined = ROOT;
  for (const key of path) {
    node = node.kind === 'dict' || (key === '-' && node.kind === 'list') ? node.entry :
      field(keysOf(node), key);
    if (!node) {
      c.words(typed.split(/[^\w-]/).pop() || '');
      return;
    }
  }
  if (node.kind !== 'map' && node.kind !== 'dict') {
    yamlValue(c, node, typed);
    return;
  }
  for (let i = row + 1; i < lines.length; i++) {
    const line = lines[i].slice(0, 1024);
    const body = line.trimStart();
    if (!body || body.startsWith('#')) {
      continue;
    }
    const indent = line.length - body.length;
    if (indent < column || (indent === column && body.startsWith('- '))) {
      break;
    }
    if (indent === column && body.includes(':')) {
      siblings.set(unquote(body.split(':')[0]), unquote(body.slice(body.indexOf(':') + 1).split(' #')[0]));
    }
  }
  const fields = keysOf(node, siblings.get('type') || '');
  const pair = /^([^:]+):\s+(.*)$/.exec(typed);
  if (pair) {
    const target = field(fields, unquote(pair[1])) || node.entry;
    if (target) {
      yamlValue(c, target, pair[2]);
    } else {
      c.words(pair[2]);
    }
  } else if (/^[\w.-]+$/.test(typed)) {
    const newline = c.text.includes('\r\n') ? '\r\n' : '\n';
    if (node.kind === 'dict') {
      c.words(typed);
    }
    for (const key of Object.keys(fields)) {
      if (siblings.has(key)) {
        continue;
      }
      const child = fields[key];
      const seq = child.kind === 'list';
      const nested = seq || child.kind === 'map' || child.kind === 'dict';
      const detail = nested ? (seq ? '[…]' : '{…}') : child.values.slice(0, 3).join(' | ');
      const suffix = nested ? ':' + newline + ' '.repeat(column + 2) + (seq ? '- ' : '') : ': ';
      c.add(typed, key, detail, c.rest.trim() ? key : key + suffix);
    }
  }
}

const GLOBAL_METHODS: Record<string, string[]> = {
  'console': ['log', 'info', 'warn', 'error'],
  'JSON': ['stringify', 'parse'],
  'Object': ['keys', 'values', 'entries', 'assign', 'fromEntries'],
  'Array': ['isArray', 'from', 'of'],
  'Math': ['max', 'min', 'floor', 'ceil', 'round', 'random', 'abs'],
  'Number': ['isInteger', 'isNaN', 'parseInt', 'parseFloat'],
  'String': ['fromCharCode']
};
const ARRAY_METHODS = 'filter map forEach find findIndex some every includes indexOf push unshift splice slice ' +
  'concat join sort reverse reduce flatMap';
const STRING_METHODS = 'replace replaceAll startsWith endsWith includes split trim toLowerCase toUpperCase match test';
const SCRIPT_WORDS = 'const let return function if else for of in while break continue switch case default new typeof ' +
  'instanceof true false null undefined try catch finally throw delete async await config console JSON Object Array ' +
  'RegExp Math String Number Boolean Date Set Map parseInt parseFloat encodeURIComponent decodeURIComponent';
const ENTRY_KEYS: string[] = [];
for (const schema of [proxySchema, proxyGroupSchema, proxyProviderSchema, ruleProviderSchema]) {
  for (const key of Object.keys(keysOf(schema))) {
    if (!ENTRY_KEYS.includes(key)) {
      ENTRY_KEYS.push(key);
    }
  }
}

function targetSchema(target: string): Schema | undefined {
  if (target === 'config') {
    return ROOT;
  }
  if (/^(proxy|proxies|nodes?)$/.test(target)) {
    return proxySchema;
  }
  if (/^(proxyGroup|group)s?$/.test(target)) {
    return proxyGroupSchema;
  }
  if (/^listeners?$/.test(target)) {
    return listenerSchema;
  }
  if (/^(proxyProvider|provider)s?$/.test(target)) {
    return proxyProviderSchema;
  }
  if (/^ruleProviders?$/.test(target)) {
    return ruleProviderSchema;
  }
  const section = field(ROOT.fields, target);
  return section?.entry || section;
}

function scriptValues(c: Candidates, typed: string, key: string, node: Schema, recurse: boolean,
  visited: Set<Schema>): void {
  if (visited.has(node)) {
    return;
  }
  visited.add(node);
  const groups: Fields[] = [node.fields];
  for (const name of Object.keys(node.variants)) {
    groups.push(node.variants[name]);
  }
  for (const group of groups) {
    const child = field(group, key);
    if (child) {
      c.plain(typed, child.values);
    }
    if (recurse) {
      for (const name of Object.keys(group)) {
        scriptValues(c, typed, key, group[name], true, visited);
      }
    }
  }
  if (recurse && node.entry) {
    scriptValues(c, typed, key, node.entry, true, visited);
  }
}

function methods(c: Candidates, typed: string, owner: string, labels: string[]): void {
  for (const label of labels) {
    const open = /^\s*\(/.test(c.rest);
    c.add(typed, label, owner, open ? label : label + '()', open ? 0 : 1);
  }
}

function script(c: Candidates, before: string): void {
  let quote = '';
  let comment = '';
  const braces: number[] = [];
  for (let i = 0; i < c.pos; i++) {
    const ch = c.text[i];
    const pair = c.text.slice(i, i + 2);
    if (comment === '//') {
      if (ch === '\n') {
        comment = '';
      }
    } else if (comment === '/*') {
      if (pair === '*/' && i + 1 < c.pos) {
        comment = '';
        i++;
      }
    } else if (quote) {
      if (ch === '\\') {
        i++;
      } else if (ch === quote) {
        quote = '';
      }
    } else if (ch === '"' || ch === "'" || ch === '`') {
      quote = ch;
    } else if ((pair === '//' || pair === '/*') && i + 1 < c.pos) {
      comment = pair;
      i++;
    } else if (ch === '{') {
      braces.push(i);
    } else if (ch === '}') {
      braces.pop();
    }
  }
  if (comment) {
    return;
  }
  if (quote) {
    before = before.slice(-256);
    const bracket = /([\w$]+)\s*\[\s*['"]([\w-]*)$/.exec(before);
    if (bracket) {
      c.plain(bracket[2], bracket[1] === 'config' ? Object.keys(ROOT.fields) : ENTRY_KEYS);
      return;
    }
    const value = /(?:([\w$]+)(?:(?:\?\.)?\[[^\]]*\])?\s*\??\.\s*([\w$]+)|([\w$]+)\s*(?:\?\.)?\[\s*['"]([\w-]+)['"]\s*\]|['"]?([\w$-]+)['"]?)\s*(?::|[!=]==?)\s*['"]([\w.-]+)$/.exec(before);
    if (value) {
      const schema = targetSchema(value[1] || value[3] || '');
      scriptValues(c, value[6], value[2] || value[4] || value[5], schema || ROOT, !schema, new Set<Schema>());
    }
    return;
  }
  const member = /([\w$]+|[\])])\s*(\.\s*([\w$]+))$/.exec(before);
  if (member) {
    const target = member[1];
    const typed = member[3];
    if (target === 'config') {
      for (const key of Object.keys(ROOT.fields)) {
        const access = key.includes('-') ? "['" + key + "']" : '.' + key;
        c.add(typed, key, 'config', access, 0, member[2].length - typed.length);
      }
    } else if (Object.keys(GLOBAL_METHODS).includes(target)) {
      methods(c, typed, target, GLOBAL_METHODS[target]);
    } else {
      methods(c, typed, 'Array', ARRAY_METHODS.split(' '));
      methods(c, typed, 'String', STRING_METHODS.split(' '));
      c.add(typed, 'length');
      for (const key of ENTRY_KEYS) {
        if (!key.includes('-')) {
          c.add(typed, key);
        }
      }
    }
    return;
  }
  const word = /[\w$]+$/.exec(before);
  if (!word || /^\d/.test(word[0])) {
    return;
  }
  if (braces.length && /(?:^|[{,])\s*[\w$]+$/.test(before)) {
    const left = c.text.slice(0, braces[braces.length - 1]).trimEnd();
    if (left && !/(?:\)|=>|\b(?:else|try|finally|do))$/.test(left)) {
      for (const key of ENTRY_KEYS) {
        const name = key.includes('-') ? "'" + key + "'" : key;
        c.add(word[0], key, '', name + (/^\s*:/.test(c.rest) ? '' : ': '));
      }
      return;
    }
  }
  c.plain(word[0], SCRIPT_WORDS.split(' '));
  c.words(word[0]);
}

export const MAX_COMPLETION_LENGTH: number = 200000;

export function editorCompletions(text: string, language: string, start: number, end: number,
  disabled: boolean = false): EditorSuggestion[] {
  if (disabled || start !== end || start <= 0 || start > text.length || text.length > MAX_COMPLETION_LENGTH ||
    (language !== 'yaml' && language !== 'javascript')) {
    return [];
  }
  const before = text.slice(text.lastIndexOf('\n', start - 1) + 1, start);
  if (!before || before.length > 1024 || /\s$/.test(before)) {
    return [];
  }
  const next = text.indexOf('\n', start);
  const candidates = new Candidates(text, start, text.slice(start, next < 0 ? text.length : next));
  if (language === 'yaml') {
    yaml(candidates, before);
  } else {
    script(candidates, before);
  }
  return candidates.items.sort((a: EditorSuggestion, b: EditorSuggestion) => b.score - a.score).slice(0, 60);
}

export function completionEdit(text: string, item: EditorSuggestion): CompletionEdit {
  return { text: text.slice(0, item.start) + item.insert + text.slice(item.end), caret: item.caret };
}
