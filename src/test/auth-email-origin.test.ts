import { expect, it } from 'vitest';
import { authEmailOrigin } from '@/lib/auth-email-origin';

it.each([
  'https://d5122d93-14c9-4dff-8210-2e016359d91b.lovableproject.com',
  'https://id-preview--d5122d93-14c9-4dff-8210-2e016359d91b.lovable.app',
  'capacitor://localhost',
])('sends email links from %s to the public app', (origin) => {
  expect(authEmailOrigin(origin)).toBe('https://second-life-project-archive.lovable.app');
});

it.each(['https://second-life-project-archive.lovable.app', 'https://gamerun.example', 'http://localhost:8080'])('preserves the normal web origin %s', (origin) => {
  expect(authEmailOrigin(origin)).toBe(origin);
});