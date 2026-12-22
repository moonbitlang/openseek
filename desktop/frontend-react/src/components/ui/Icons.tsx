import React from 'react';

interface IconProps {
  size?: number;
  className?: string;
}

const base = (size = 16): React.SVGProps<SVGSVGElement> => ({
  width: size,
  height: size,
  viewBox: '0 0 16 16',
  fill: 'none',
  stroke: 'currentColor',
  strokeWidth: 1.4,
  strokeLinecap: 'round',
  strokeLinejoin: 'round',
  'aria-hidden': true,
});

export function SidebarIcon({ size = 16, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <rect x="2" y="2.5" width="12" height="11" rx="2" />
      <line x1="6" y1="2.5" x2="6" y2="13.5" />
    </svg>
  );
}

export function PanelRightIcon({ size = 16, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <rect x="2" y="2.5" width="12" height="11" rx="2" />
      <line x1="10" y1="2.5" x2="10" y2="13.5" />
    </svg>
  );
}

export function TerminalIcon({ size = 16, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <rect x="2" y="2.5" width="12" height="11" rx="2" />
      <polyline points="5 6.5 7 8.5 5 10.5" />
      <line x1="8.5" y1="10.5" x2="11" y2="10.5" />
    </svg>
  );
}

export function SearchIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <circle cx="7" cy="7" r="4.5" />
      <line x1="10.5" y1="10.5" x2="13.5" y2="13.5" />
    </svg>
  );
}

export function PlusIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <line x1="8" y1="3" x2="8" y2="13" />
      <line x1="3" y1="8" x2="13" y2="8" />
    </svg>
  );
}

export function FolderIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <path d="M2 4.5a1.5 1.5 0 0 1 1.5-1.5h2.6l1.3 1.5h5.1A1.5 1.5 0 0 1 14 6v5.5a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5z" />
    </svg>
  );
}

export function LaptopIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <rect x="3" y="3" width="10" height="7" rx="1" />
      <line x1="1.5" y1="12.5" x2="14.5" y2="12.5" />
    </svg>
  );
}

export function ChevronDownIcon({ size = 13, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <polyline points="4 6 8 10 12 6" />
    </svg>
  );
}

export function ChevronRightIcon({ size = 13, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <polyline points="6 4 10 8 6 12" />
    </svg>
  );
}

export function AccountIcon({ size = 16, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <circle cx="8" cy="8" r="6" />
      <circle cx="8" cy="6.2" r="2" />
      <path d="M4.5 12.2a4 4 0 0 1 7 0" />
    </svg>
  );
}

export function SettingsIcon({ size = 16, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <circle cx="8" cy="8" r="2.2" />
      <path d="M8 2.2v1.3M8 12.5v1.3M2.2 8h1.3M12.5 8h1.3M3.9 3.9l.9.9M11.2 11.2l.9.9M12.1 3.9l-.9.9M4.8 11.2l-.9.9" />
    </svg>
  );
}

export function TargetIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <circle cx="8" cy="8" r="5.5" />
      <circle cx="8" cy="8" r="2.5" />
      <circle cx="8" cy="8" r="0.6" fill="currentColor" />
    </svg>
  );
}

export function FileDiffIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <path d="M4 2.5h5l3 3v8H4z" />
      <line x1="6.5" y1="8.5" x2="9.5" y2="8.5" />
      <line x1="8" y1="7" x2="8" y2="10" />
    </svg>
  );
}

export function FileIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <path d="M4 2.5h5l3 3v8H4z" />
      <polyline points="9 2.5 9 5.5 12 5.5" />
    </svg>
  );
}

export function ListIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <line x1="5" y1="4.5" x2="13" y2="4.5" />
      <line x1="5" y1="8" x2="13" y2="8" />
      <line x1="5" y1="11.5" x2="13" y2="11.5" />
      <circle cx="2.7" cy="4.5" r="0.6" fill="currentColor" />
      <circle cx="2.7" cy="8" r="0.6" fill="currentColor" />
      <circle cx="2.7" cy="11.5" r="0.6" fill="currentColor" />
    </svg>
  );
}

export function CopyIcon({ size = 14, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <rect x="5.5" y="5.5" width="7.5" height="8" rx="1.2" />
      <path d="M10.5 5.5V3.7A1.2 1.2 0 0 0 9.3 2.5H4.2A1.2 1.2 0 0 0 3 3.7v6.6a1.2 1.2 0 0 0 1.2 1.2h1.3" />
    </svg>
  );
}

export function EditIcon({ size = 14, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <path d="M10.8 2.8l2.4 2.4-7.2 7.2-3 .6.6-3z" />
    </svg>
  );
}

export function ExportIcon({ size = 15, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <path d="M3 10.5v2a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1v-2" />
      <polyline points="5.5 5.5 8 3 10.5 5.5" />
      <line x1="8" y1="3" x2="8" y2="10" />
    </svg>
  );
}

export function ExpandIcon({ size = 14, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <polyline points="10 2.5 13.5 2.5 13.5 6" />
      <polyline points="6 13.5 2.5 13.5 2.5 10" />
      <line x1="13.5" y1="2.5" x2="9.5" y2="6.5" />
      <line x1="2.5" y1="13.5" x2="6.5" y2="9.5" />
    </svg>
  );
}

export function CloseIcon({ size = 14, className }: IconProps) {
  return (
    <svg {...base(size)} className={className}>
      <line x1="4" y1="4" x2="12" y2="12" />
      <line x1="12" y1="4" x2="4" y2="12" />
    </svg>
  );
}

export function MoreIcon({ size = 14, className }: IconProps) {
  return (
    <svg {...base(size)} className={className} fill="currentColor" stroke="none">
      <circle cx="8" cy="3.5" r="1.1" />
      <circle cx="8" cy="8" r="1.1" />
      <circle cx="8" cy="12.5" r="1.1" />
    </svg>
  );
}

export function PixelMoonLogo({ size = 44 }: { size?: number }) {
  // 8x8 pixelated crescent MoonBit mark matching the New Chat empty state
  const grid = [
    '..1122..',
    '.111122.',
    '11111222',
    '11111222',
    '11111222',
    '11111222',
    '.111122.',
    '..1122..',
  ];
  return (
    <svg width={size} height={size} viewBox="0 0 80 80" aria-hidden="true" className="pixel-logo">
      {grid.map((row, y) =>
        row.split('').map((cell, x) => {
          if (cell === '.') return null;
          const isDark = cell === '2';
          return (
            <rect
              key={`${x}-${y}`}
              x={x * 10 + 1}
              y={y * 10 + 1}
              width="8"
              height="8"
              rx="1.2"
              fill={isDark ? 'var(--color-moonbit-logo-primary)' : 'var(--color-moonbit-logo-secondary)'}
            />
          );
        }),
      )}
    </svg>
  );
}
