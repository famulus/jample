// Where the Rails API lives. In development the Vite server (:5173) talks to Rails on :3000.
// The release image serves this UI from Rails itself and builds with VITE_JAMPLE_API="", so
// requests go to the same origin, whatever port the release stack runs on.
export const API = import.meta.env.VITE_JAMPLE_API ?? 'http://localhost:3000';
