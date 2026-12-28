#!/usr/bin/env python3
"""Generate the monochrome SVG icon set used by the app shell and common kit.

Usage: python3 tools/gen_icons.py <out_dir>   (out_dir = entry/src/main/resources/base/media)

All icons are 24x24, fill="#000000" paths so ArkUI Image().fillColor() can tint
them with the active theme color. Geometry is hand-drawn / Material-style.
"""
import os
import sys

ICONS = {
    # bottom navigation
    'ic_tab_dashboard': '<rect x="3" y="3" width="8" height="8" rx="2"/>'
                        '<rect x="13" y="3" width="8" height="8" rx="2"/>'
                        '<rect x="3" y="13" width="8" height="8" rx="2"/>'
                        '<rect x="13" y="13" width="8" height="8" rx="2"/>',
    'ic_tab_proxies': '<path d="M2 21l21-9L2 3v7l15 2-15 2z"/>',
    'ic_tab_profiles': '<path fill-rule="evenodd" clip-rule="evenodd" d="M6 2h8l6 6v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zm8 1.5V8h4.5L14 3.5zM8 12h8v1.6H8V12zm0 4h8v1.6H8V16z"/>',
    'ic_tab_tools': '<path d="M22.7 19l-9.1-9.1c.9-2.3.4-5-1.5-6.9-2-2-5-2.4-7.4-1.3L9 6 6 9 1.6 4.7C.4 7.1.9 10.1 2.9 12.1c1.9 1.9 4.6 2.4 6.9 1.5l9.1 9.1c.4.4 1 .4 1.4 0l2.3-2.3c.5-.4.5-1.1.1-1.4z"/>',
    # more sheet entries
    'ic_more': '<circle cx="5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="19" cy="12" r="2"/>',
    'ic_requests': '<path d="M6.99 11L3 15l3.99 4v-3H14v-2H6.99v-3zM21 9l-3.99-4v3H10v2h7.01v3L21 9z"/>',
    'ic_resources': '<path d="M11.99 18.54l-7.37-5.73L3 14.07l9 7 9-7-1.63-1.27-7.38 5.74zM12 16l7.36-5.73L21 9l-9-7-9 7 1.63 1.27L12 16z"/>',
    'ic_logs': '<rect x="3" y="5" width="18" height="2" rx="1"/><rect x="3" y="11" width="18" height="2" rx="1"/><rect x="3" y="17" width="12" height="2" rx="1"/>',
    'ic_usage': '<rect x="4" y="13" width="4" height="7" rx="1"/><rect x="10" y="8" width="4" height="12" rx="1"/><rect x="16" y="4" width="4" height="16" rx="1"/>',
    # navigation / actions
    'ic_arrow_back': '<path d="M20 11H7.8l5.6-5.6L12 4l-8 8 8 8 1.4-1.4L7.8 13H20v-2z"/>',
    'ic_chevron_right': '<path d="M9.4 6L8 7.4l4.6 4.6L8 16.6 9.4 18l6-6z"/>',
    'ic_close': '<path d="M19 6.41L17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z"/>',
    'ic_check': '<path d="M9 16.2L4.8 12l-1.4 1.4L9 19 21 7l-1.4-1.4z"/>',
    'ic_add': '<path d="M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z"/>',
    'ic_search': '<path fill-rule="evenodd" clip-rule="evenodd" d="M15.5 14h-.79l-.28-.27a6.5 6.5 0 1 0-.7.7l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0A4.5 4.5 0 1 1 14 9.5 4.5 4.5 0 0 1 9.5 14z"/>',
    'ic_reset': '<path d="M17.65 6.35A7.95 7.95 0 0 0 12 4a8 8 0 1 0 7.73 10h-2.08A6 6 0 1 1 12 6c1.66 0 3.14.69 4.22 1.78L13 11h7V4l-2.35 2.35z"/>',
    'ic_edit': '<path d="M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z"/>',
    'ic_delete': '<path d="M6 19a2 2 0 0 0 2 2h8a2 2 0 0 0 2-2V7H6v12zM19 4h-3.5l-1-1h-5l-1 1H5v2h14V4z"/>',
    # tools / pages
    'ic_theme': '<circle cx="12" cy="12" r="4.5"/>'
                '<rect x="11" y="1.5" width="2" height="3.5" rx="1"/>'
                '<rect x="11" y="19" width="2" height="3.5" rx="1"/>'
                '<rect x="1.5" y="11" width="3.5" height="2" rx="1"/>'
                '<rect x="19" y="11" width="3.5" height="2" rx="1"/>'
                '<g transform="rotate(45 12 12)">'
                '<rect x="11" y="1.5" width="2" height="3.5" rx="1"/>'
                '<rect x="11" y="19" width="2" height="3.5" rx="1"/>'
                '<rect x="1.5" y="11" width="3.5" height="2" rx="1"/>'
                '<rect x="19" y="11" width="3.5" height="2" rx="1"/>'
                '</g>',
    'ic_language': '<path fill-rule="evenodd" clip-rule="evenodd" d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm0 2c1.1 0 2.4 1.7 2.9 4H9.1C9.6 5.7 10.9 4 12 4zM8.9 10h6.2c.1.7.1 1.3.1 2s0 1.3-.1 2H8.9c-.1-.7-.1-1.3-.1-2s0-1.3.1-2zM5.1 10h1.8c-.1.7-.1 1.3-.1 2s0 1.3.1 2H5.1a7.9 7.9 0 0 1 0-4zm.8 6h1.9c.3 1.6.8 3 1.5 4a8 8 0 0 1-3.4-4zm3.2 0h5.8c-.5 2.3-1.8 4-2.9 4s-2.4-1.7-2.9-4zm6.4 4c.7-1 1.2-2.4 1.5-4h1.9a8 8 0 0 1-3.4 4zM17.2 14c.1-.7.1-1.3.1-2s0-1.3-.1-2h1.8a7.9 7.9 0 0 1 0 4h-1.8zm1.5-6h-1.9c-.3-1.6-.8-3-1.5-4a8 8 0 0 1 3.4 4z"/>',
    'ic_settings': '<path fill-rule="evenodd" clip-rule="evenodd" d="M19.14 12.94c.04-.31.06-.63.06-.94s-.02-.63-.06-.94l2.03-1.58a.5.5 0 0 0 .12-.64l-1.92-3.32a.5.5 0 0 0-.61-.22l-2.39.96a7.03 7.03 0 0 0-1.62-.94l-.36-2.54a.5.5 0 0 0-.5-.42h-3.84a.5.5 0 0 0-.5.42l-.36 2.54c-.58.24-1.12.55-1.62.94l-2.39-.96a.5.5 0 0 0-.61.22L2.74 8.84a.5.5 0 0 0 .12.64l2.03 1.58c-.04.31-.06.63-.06.94s.02.63.06.94l-2.03 1.58a.5.5 0 0 0-.12.64l1.92 3.32a.5.5 0 0 0 .61.22l2.39-.96c.5.39 1.04.7 1.62.94l.36 2.54a.5.5 0 0 0 .5.42h3.84a.5.5 0 0 0 .5-.42l.36-2.54c.58-.24 1.12-.55 1.62-.94l2.39.96a.5.5 0 0 0 .61-.22l1.92-3.32a.5.5 0 0 0-.12-.64l-2.03-1.58zM12 15.5A3.5 3.5 0 1 1 12 8.5a3.5 3.5 0 0 1 0 7z"/>',
}


def main():
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    for name, body in ICONS.items():
        svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" '
               'fill="#000000">' + body + '</svg>\n')
        with open(os.path.join(out_dir, name + '.svg'), 'w', encoding='utf-8') as f:
            f.write(svg)
    print('wrote %d svg icons to %s' % (len(ICONS), out_dir))


if __name__ == '__main__':
    main()
