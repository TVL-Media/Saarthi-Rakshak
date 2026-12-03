/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** The server's address (default http://localhost:3000). */
  readonly VITE_API_URL?: string;
  /** Google Maps key; without it the map shows "not set up" and the list still works. */
  readonly VITE_GOOGLE_MAPS_API_KEY?: string;
}
