import React, { useEffect, useRef, useState } from 'react';
import { CloseIcon } from './Icons';

export interface MenuItemSpec {
  id: string;
  label: string;
  description?: string;
  danger?: boolean;
  disabled?: boolean;
  onSelect: () => void;
}

export function DropdownMenu({
  triggerLabel,
  triggerClassName = 'ghost-control',
  items,
  align = 'left',
  direction = 'down',
}: {
  triggerLabel: React.ReactNode;
  triggerClassName?: string;
  items: MenuItemSpec[];
  align?: 'left' | 'right';
  direction?: 'up' | 'down';
}) {
  const [open, setOpen] = useState(false);
  const containerRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (e: MouseEvent) => {
      if (!containerRef.current?.contains(e.target as Node)) setOpen(false);
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', onPointerDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  }, [open]);

  return (
    <div
      ref={containerRef}
      className="react-menu-wrap"
      data-menu-align={align}
      data-direction={direction}
    >
      <button
        type="button"
        className={triggerClassName}
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={() => setOpen((v) => !v)}
      >
        {triggerLabel}
      </button>
      {open && (
        <div role="menu" className="react-menu-popover menu-surface">
          {items.map((item) => (
            <button
              key={item.id}
              type="button"
              role="menuitem"
              className="react-menu-item menu-option"
              disabled={item.disabled}
              data-danger={item.danger ? 'true' : undefined}
              onClick={() => {
                setOpen(false);
                item.onSelect();
              }}
            >
              <span>{item.label}</span>
              {item.description && <small>{item.description}</small>}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export function Modal({
  title,
  size = 'large',
  onClose,
  children,
  footer,
}: {
  title: string;
  size?: 'small' | 'medium' | 'large';
  onClose: () => void;
  children: React.ReactNode;
  footer?: React.ReactNode;
}) {
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [onClose]);

  return (
    <div className="react-dialog-backdrop" onClick={onClose}>
      <dialog
        open
        aria-label={title}
        data-slot="dialog"
        className={`dialog-surface dialog-scroll-layout dialog-size-${size}`}
        onClick={(e) => e.stopPropagation()}
      >
        <div style={{ display: 'contents' }}>
          <div data-slot="dialog-header" style={{ display: 'flex', alignItems: 'center' }}>
            <h2 style={{ margin: 0, fontSize: 'var(--font-size-md)', fontWeight: 600 }}>{title}</h2>
          </div>
          <div className="dialog-scroll-body" style={{ display: 'flex', flexDirection: 'column', overflow: 'hidden' }}>
            <div style={{ flex: 1, minHeight: 0, overflow: 'auto', padding: 'var(--space-6)' }}>
              {children}
            </div>
            {footer && (
              <footer
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'flex-end',
                  gap: 'var(--space-4)',
                  padding: 'var(--space-4) var(--space-6)',
                  borderTop: '1px solid var(--color-border)',
                }}
              >
                {footer}
              </footer>
            )}
          </div>
        </div>
        <form method="dialog" onSubmit={(e) => { e.preventDefault(); onClose(); }}>
          <button
            type="submit"
            data-slot="dialog-close"
            className="icon-button"
            aria-label="Close"
          >
            <span className="icon">
              <CloseIcon />
            </span>
          </button>
        </form>
      </dialog>
    </div>
  );
}

export function SegmentedControl<T extends string>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: Array<{ value: T; label: string; disabled?: boolean }>;
  onChange: (value: T) => void;
}) {
  return (
    <div role="group" aria-label={label} className="segmented-control">
      {options.map((opt) => (
        <button
          key={opt.value}
          type="button"
          className={`segmented-option${opt.value === value ? ' active' : ''}`}
          aria-pressed={opt.value === value}
          disabled={opt.disabled}
          onClick={() => onChange(opt.value)}
        >
          {opt.label}
        </button>
      ))}
    </div>
  );
}

export function Switch({
  label,
  checked,
  onChange,
}: {
  label: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
}) {
  return (
    <button
      type="button"
      role="switch"
      className={`button${checked ? ' primary' : ''}`}
      aria-checked={checked}
      aria-label={label}
      onClick={() => onChange(!checked)}
    >
      {checked ? 'Enabled' : 'Disabled'}
    </button>
  );
}
