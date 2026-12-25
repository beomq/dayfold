const paths = {
  calendar: '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4m10-4v4M3 10h18"/>',
  calendarDays:
    '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4m10-4v4M3 10h18m-14 4h1m3 0h1m3 0h1m-9 3h1m3 0h1"/>',
  grid: '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>',
  list: '<path d="M9 6h11M9 12h11M9 18h11"/><path d="M4 6h.01M4 12h.01M4 18h.01" stroke-width="3"/>',
  week: '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M9 4v16m6-16v16"/>',
  day: '<rect x="4" y="4" width="16" height="16" rx="2.5"/><path d="M4 9h16"/>',
  link: '<path d="m10 13 4-4m-2.3-2.7 2.2-2.2a4.5 4.5 0 0 1 6.4 6.4l-2.7 2.7a4.5 4.5 0 0 1-6.4 0m1.1 4.5-2.2 2.2a4.5 4.5 0 0 1-6.4-6.4l2.7-2.7a4.5 4.5 0 0 1 6.4 0"/>',
  layers: '<path d="m12 3 9 5-9 5-9-5 9-5Zm-9 9 9 5 9-5m-18 5 9 5 9-5"/>',
  chevronLeft: '<path d="m14.5 5-7 7 7 7"/>',
  chevronRight: '<path d="m9 5 7 7-7 7"/>',
  chevronDown: '<path d="m6 9 6 6 6-6"/>',
  plus: '<path d="M12 5v14m-7-7h14"/>',
  check: '<path d="m5 12 4.5 4.5L19 7"/>',
  x: '<path d="m6 6 12 12M18 6 6 18"/>',
  search: '<circle cx="10.7" cy="10.7" r="6.7"/><path d="m16 16 4.8 4.8"/>',
  briefcase:
    '<rect x="3" y="7" width="18" height="13" rx="2.5"/><path d="M8 7V5.5A1.5 1.5 0 0 1 9.5 4h5A1.5 1.5 0 0 1 16 5.5V7M3 12c5 3.5 13 3.5 18 0m-9 1v2"/>',
  code: '<path d="m8 7-5 5 5 5m8-10 5 5-5 5m-3-12-2 14"/>',
  dumbbell: '<path d="m6.5 6.5 11 11M4 9l5-5m6 16 5-5M2.5 7.5l5-5m9 19 5-5" transform="rotate(90 12 12)"/>',
  users:
    '<circle cx="9" cy="8" r="3"/><path d="M3 20v-2a6 6 0 0 1 12 0v2m1-15a3 3 0 0 1 0 6m2 3c2 .7 3 2.3 3 5"/>',
  heart:
    '<path d="M20.3 5.8c-2.3-2.2-5.6-1.5-8.3 1.3-2.6-2.8-5.9-3.5-8.2-1.3-2.4 2.4-1.9 5.8.2 8L12 21l8-7.2c2.2-2.1 2.6-5.5.3-8Z"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7v5l3.5 2"/>',
  mapPin: '<path d="M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0Z"/><circle cx="12" cy="10" r="2.2"/>',
  menu: '<path d="M3 6h18M3 12h18M3 18h18"/>',
  filter:
    '<path d="M4 6h8m4 0h4M4 12h3m4 0h9M4 18h10m4 0h2"/><circle cx="14" cy="6" r="2"/><circle cx="9" cy="12" r="2"/><circle cx="16" cy="18" r="2"/>',
  sample: '<path d="M8 3h8m-6 0v6l-6 9c-.8 1.3.2 3 1.8 3h12.4c1.6 0 2.6-1.7 1.8-3l-6-9V3M7 15h10"/>',
  copy: '<rect x="8" y="8" width="12" height="13" rx="2"/><path d="M16 8V5a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h3"/>',
  external: '<path d="M14 4h6v6m0-6-9 9m-1-8H5a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-5"/>',
  chart: '<path d="M4 19h16M7 15v-4m5 4V5m5 10V8"/>',
  pie: '<path d="M20.3 14A8.6 8.6 0 1 1 10 3.6v9.2h10.5Z"/><path d="M14 3.5a8 8 0 0 1 6.5 6.5H14Z"/>',
  timer: '<circle cx="12" cy="14" r="7.5"/><path d="M9 2h6m-3 0v4m7 1 1.5-1.5M12 10v4l2 1"/>',
  cloud: '<path d="M7 18a5 5 0 1 1 .9-9.9A6.5 6.5 0 0 1 20 11a3.6 3.6 0 0 1-1 7Z"/>',
  device: '<rect x="3" y="4" width="18" height="13" rx="2"/><path d="M8 21h8m-4-4v4"/>',
  folder: '<path d="M3 8V6a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8Z"/>',
  sparkle: '<path d="m12 3 2.2 6.8L21 12l-6.8 2.2L12 21l-2.2-6.8L3 12l6.8-2.2L12 3Z"/>',
};
export function icon(name, size = 18) {
  if (name === 'google')
    return (
      '<svg width="' +
      size +
      '" height="' +
      size +
      '" viewBox="0 0 24 24" aria-hidden="true"><path fill="#4285F4" d="M21.6 12.23c0-.71-.06-1.39-.18-2.05H12v3.89h5.38a4.59 4.59 0 0 1-2 3.01v2.5h3.24c1.89-1.75 2.98-4.32 2.98-7.35Z"/><path fill="#34A853" d="M12 22c2.7 0 4.96-.89 6.62-2.42l-3.24-2.5c-.9.6-2.05.97-3.38.97-2.61 0-4.82-1.76-5.61-4.12H3.05v2.59A10 10 0 0 0 12 22Z"/><path fill="#FBBC05" d="M6.39 13.93a6 6 0 0 1 0-3.86V7.48H3.05a10 10 0 0 0 0 9.04l3.34-2.59Z"/><path fill="#EA4335" d="M12 5.95c1.47 0 2.79.51 3.83 1.51l2.87-2.87A9.6 9.6 0 0 0 12 2a10 10 0 0 0-8.95 5.48l3.34 2.59C7.18 7.71 9.39 5.95 12 5.95Z"/></svg>'
    );
  return (
    '<svg width="' +
    size +
    '" height="' +
    size +
    '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
    (paths[name] || paths.calendar) +
    '</svg>'
  );
}
