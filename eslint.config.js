// Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
// SPDX-License-Identifier: MIT
// Lint config for the phone panel (phone/panel.js) and the service worker
// (phone/sw.js). Install dev deps with `bun install` (or `npm install`), then
// run `bun run lint` / `npm run lint`.
const js = require('@eslint/js');

// Browser globals used by the panel. Kept as an explicit list so a new
// undeclared identifier still trips no-undef instead of silently working.
const browserGlobals = {
  window: 'readonly', document: 'readonly', navigator: 'readonly',
  localStorage: 'readonly', sessionStorage: 'readonly',
  fetch: 'readonly', console: 'readonly',
  setTimeout: 'readonly', setInterval: 'readonly',
  clearTimeout: 'readonly', clearInterval: 'readonly',
  queueMicrotask: 'readonly', requestIdleCallback: 'readonly',
  cancelIdleCallback: 'readonly', structuredClone: 'readonly',
  URL: 'readonly', URLSearchParams: 'readonly',
  FormData: 'readonly', Headers: 'readonly', Request: 'readonly', Response: 'readonly',
  AbortController: 'readonly', AbortSignal: 'readonly', crypto: 'readonly',
  TextEncoder: 'readonly', TextDecoder: 'readonly',
  Blob: 'readonly', File: 'readonly', FileReader: 'readonly',
  Image: 'readonly', Audio: 'readonly', Notification: 'readonly',
  WebSocket: 'readonly', EventSource: 'readonly',
  performance: 'readonly', location: 'readonly', history: 'readonly',
  screen: 'readonly', innerWidth: 'readonly', innerHeight: 'readonly',
  alert: 'readonly', confirm: 'readonly', prompt: 'readonly',
  atob: 'readonly', btoa: 'readonly', ClipboardItem: 'readonly',
  getComputedStyle: 'readonly', matchMedia: 'readonly',
  requestAnimationFrame: 'readonly', cancelAnimationFrame: 'readonly',
  scrollTo: 'readonly', scrollBy: 'readonly', scrollIntoView: 'readonly',
  ResizeObserver: 'readonly', IntersectionObserver: 'readonly',
  MutationObserver: 'readonly', CustomEvent: 'readonly', Event: 'readonly',
  KeyboardEvent: 'readonly', MouseEvent: 'readonly', TouchEvent: 'readonly',
  PointerEvent: 'readonly', FocusEvent: 'readonly', WheelEvent: 'readonly',
  ClipboardEvent: 'readonly', DragEvent: 'readonly', InputEvent: 'readonly',
  SubmitEvent: 'readonly', ErrorEvent: 'readonly', PromiseRejectionEvent: 'readonly',
  CloseEvent: 'readonly', MessageEvent: 'readonly', ProgressEvent: 'readonly',
  StorageEvent: 'readonly', HashChangeEvent: 'readonly', PopStateEvent: 'readonly',
  PageTransitionEvent: 'readonly', DeviceOrientationEvent: 'readonly',
  DeviceMotionEvent: 'readonly', MediaQueryListEvent: 'readonly',
  AnimationEvent: 'readonly', TransitionEvent: 'readonly',
  SecurityPolicyViolationEvent: 'readonly', BeforeUnloadEvent: 'readonly',
  UnhandledRejectionEvent: 'readonly', ReportBody: 'readonly', Report: 'readonly',
  ReportingObserver: 'readonly', PerformanceObserver: 'readonly',
  PerformanceEntry: 'readonly', PerformanceMark: 'readonly',
  PerformanceMeasure: 'readonly', PerformanceNavigationTiming: 'readonly',
  PerformanceResourceTiming: 'readonly', PerformancePaintTiming: 'readonly',
  PerformanceServerTiming: 'readonly', PerformanceTiming: 'readonly',
  PerformanceNavigation: 'readonly', Performance: 'readonly',
  ServiceWorker: 'readonly', ServiceWorkerContainer: 'readonly',
  AddEventListenerOptions: 'readonly', BlobEvent: 'readonly'
};

// Service worker scope: no DOM, but Web Worker + Cache APIs.
const workerGlobals = {
  self: 'readonly',
  caches: 'readonly',
  fetch: 'readonly',
  console: 'readonly',
  Response: 'readonly',
  Request: 'readonly',
  URL: 'readonly',
  setTimeout: 'readonly',
  clearTimeout: 'readonly',
  XMLHttpRequest: 'readonly',
  WebSocket: 'readonly',
  cacheNames: 'readonly'
};

module.exports = [
  js.configs.recommended,
  {
    files: ['phone/panel.js'],
    languageOptions: {
      ecmaVersion: 2022,
      sourceType: 'script',
      globals: browserGlobals
    }
  },
  {
    files: ['phone/sw.js'],
    languageOptions: {
      ecmaVersion: 2022,
      sourceType: 'script',
      globals: workerGlobals
    }
  },
  {
    // Optional catches are used on purpose: the panel logs the message itself
    // and keeps the UI responsive instead of surfacing every failure.
    rules: {
      'no-empty': ['error', { allowEmptyCatch: true }],
      'no-unused-vars': ['error', {
        args: 'after-used',
        argsIgnorePattern: '^_',
        caughtErrors: 'none',
        varsIgnorePattern: '^_'
      }]
    }
  }
];
