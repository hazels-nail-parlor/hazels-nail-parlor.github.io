# Hazel's Nail Parlor: booking site

Plain HTML, CSS and JavaScript. No build step. Hosted on GitHub Pages, data in Supabase.

## Pages
| File | Who | What |
|---|---|---|
| `index.html` | clients | landing page and booking form |
| `status.html` | clients | their booking status, opened from a private link (`status.html?t=...`) |
| `admin.html` | Hazel and developer | dashboard, sign-in required (`/admin`) |

Shared: `style.css`, `config.js` (Supabase URL and public key, WhatsApp, Instagram, TikTok), `api.js`, `images/`.

## Run locally
Open the folder in VS Code and use the **Live Server** extension (right-click `index.html`, Open with Live Server). The local site talks to the real Supabase project, so test bookings are real: delete them from the `bookings` table afterwards.

## Deploy
Commit and push in GitHub Desktop. GitHub Pages republishes in a minute or two.

## Database (`supabase/`)
Run each file once, in order, in Supabase > SQL Editor:
1. `01_schema.sql` tables, security rules, booking functions
2. `02_admins.sql` admin emails. **Keep the placeholder emails in Git.** Put the real ones only in the SQL Editor.
3. `03_inspo.sql` design-photo storage
4. `04_reschedule.sql` real times, change requests, client notes

Settings live in the single row of the `settings` table (slot times, working days, cutoff hours).

## Keep-alive
`.github/workflows/keepalive.yml` pings the database every 3 days so the free project isn't paused. Backup plan: a daily cron on the Worketech hosting.

## Never commit
The database password, the `service_role` / secret key, or real admin emails. The publishable key in `config.js` is meant to be public.
