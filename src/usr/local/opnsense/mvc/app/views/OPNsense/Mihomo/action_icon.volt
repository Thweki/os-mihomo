{# Decorative SVG. The containing control or metric supplies its localized name. #}
{% set paths = [
    'refresh': 'M20 4v5h-5 M20 9a8 8 0 1 0 0 6',
    'download': 'M12 3v12 M7 10l5 5 5-5 M4 16v4h16v-4',
    'down': 'M12 3v17 M5 13l7 7 7-7',
    'up': 'M12 21V4 M5 11l7-7 7 7',
    'close': 'M6 6l12 12 M18 6L6 18',
    'previous': 'M15 5l-7 7 7 7',
    'next': 'M9 5l7 7-7 7',
    'edit': 'M4 20l1-5L16 4a2 2 0 0 1 4 4L9 19z M14 6l4 4',
    'preview': 'M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0z',
    'copy': 'M9 8h11v13H9z M6 16H4V3h11v2',
    'help': 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0z M9 9a3 3 0 0 1 6 0c0 2-3 2.5-3 5 M12 17h.01',
    'trash': 'M4 6h16 M9 6V3h6v3 M6 6l1 15h10l1-15 M10 10v7 M14 10v7'
] %}
<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor"
     stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;" aria-hidden="true" focusable="false">
    <path d="{{ paths[icon] }}"/>
</svg>
