# Phone alerts: setup (about 15 minutes)

1. **Make keys.** On your PC, in any folder: `npx web-push generate-vapid-keys`. Keep the private key secret.
2. **Public key into the site.** In `config.js`, set `VAPID: "<public key>"`.
3. **Create the function.** Supabase > Edge Functions > Deploy a new function > name it `notify` > paste `functions/notify/index.ts`. In its settings turn **Verify JWT off**. Deploy.
4. **Add secrets.** Edge Functions > Secrets: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (like `mailto:you@example.com`), `NOTIFY_SECRET` (any long random text).
5. **Run `05_notify.sql`** in the SQL Editor, then connect it (use the same NOTIFY_SECRET):
   ```sql
   update public.settings
   set notify_url = 'https://tbryxuxpkckkrdfmppvo.supabase.co/functions/v1/notify',
       notify_secret = 'THE-SAME-NOTIFY_SECRET'
   where id = 1;
   ```
   (Keep the real secret out of Git.)
6. **Upload the site files:** `admin.html`, `config.js`, `sw.js`, `admin.webmanifest`, `icons/`.
7. **On Hazel's iPhone** (iOS 16.4+): open the `/admin` page in **Safari**, tap Share > **Add to Home Screen**, open the new icon, sign in, go to Settings > Notifications > **Turn on alerts**, and allow.
8. **Test:** make a booking from another device. The alert should arrive within seconds.

## If something doesn't work
- **No row in the `push_subs` table after turning alerts on:** the browser blocked it, or `VAPID` in `config.js` is empty or wrong.
- **Row exists but no alert:** run `select * from net._http_response order by created desc limit 5;` in the SQL Editor. Status 401 = the secret doesn't match, 404 = wrong function URL, 500 = see the function's Logs tab.
- **Logs say the service key is missing:** add a secret `SERVICE_KEY` with your secret key from Settings > API keys.
