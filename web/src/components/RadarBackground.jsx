import React from 'react';

export function RadarBackground({ active = false }) {
  return (
    <div
      className={`radar-stage pointer-events-none fixed inset-0 flex items-center justify-center overflow-hidden ${
        active ? 'radar-stage-active' : ''
      }`}
      aria-hidden="true"
    >
      <div className="relative w-[min(148vmin,820px)] h-[min(148vmin,820px)] shrink-0">
        <div className="radar-glow absolute inset-[26%] rounded-full" />

        <div className="radar-guide absolute inset-[35%] rounded-full" />
        <div className="radar-guide absolute inset-[21%] rounded-full" />
        <div className="radar-guide absolute inset-[7%] rounded-full" />

        <div className="radar-wave absolute inset-0 rounded-full" style={{ animationDelay: '0s' }} />
        <div className="radar-wave absolute inset-0 rounded-full" style={{ animationDelay: '-1.2s' }} />
        <div className="radar-wave absolute inset-0 rounded-full" style={{ animationDelay: '-2.4s' }} />
        <div className="radar-wave absolute inset-0 rounded-full" style={{ animationDelay: '-3.6s' }} />
      </div>
    </div>
  );
}
