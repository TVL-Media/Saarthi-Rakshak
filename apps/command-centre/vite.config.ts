import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// The Command Centre website for staff. The server's COMMAND_CENTRE_ORIGIN must match this address.
export default defineConfig({
  plugins: [react()],
  // Read VITE_* settings from the one .env at the project root.
  envDir: '../..',
  server: { port: 5174, strictPort: true },
  preview: { port: 5174, strictPort: true },
});
