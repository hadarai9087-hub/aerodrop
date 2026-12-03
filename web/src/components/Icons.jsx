import React from 'react';
import { Globe, Laptop, Monitor, Smartphone, Tablet } from 'lucide-react';

export function AeroDropMark({ className = 'w-7 h-7' }) {
  return (
    <svg
      viewBox="0 0 32 32"
      fill="none"
      aria-hidden="true"
      className={className}
    >
      <circle cx="16" cy="20" r="2.2" fill="currentColor" />
      <path
        d="M11.6 17.5a5.5 5.5 0 0 1 8.8 0"
        stroke="currentColor"
        strokeWidth="2.1"
        strokeLinecap="round"
      />
      <path
        d="M8.1 14.3a10 10 0 0 1 15.8 0"
        stroke="currentColor"
        strokeWidth="2.1"
        strokeLinecap="round"
      />
      <path
        d="M4.8 11.1a14.5 14.5 0 0 1 22.4 0"
        stroke="currentColor"
        strokeWidth="2.1"
        strokeLinecap="round"
        opacity="0.72"
      />
    </svg>
  );
}

export function DeviceTypeIcon({ type, className = 'w-6 h-6' }) {
  switch (type) {
    case 'iphone':
    case 'android':
      return <Smartphone className={className} strokeWidth={1.8} aria-hidden="true" />;
    case 'ipad':
      return <Tablet className={className} strokeWidth={1.8} aria-hidden="true" />;
    case 'windows':
      return <Monitor className={className} strokeWidth={1.8} aria-hidden="true" />;
    case 'mac':
      return <Laptop className={className} strokeWidth={1.8} aria-hidden="true" />;
    case 'web':
    default:
      return <Globe className={className} strokeWidth={1.8} aria-hidden="true" />;
  }
}

export const DEVICE_TYPE_OPTIONS = [
  { value: 'windows', label: 'Windows' },
  { value: 'mac', label: 'Mac' },
  { value: 'iphone', label: 'iPhone' },
  { value: 'ipad', label: 'iPad' },
  { value: 'web', label: 'Browser' }
];
