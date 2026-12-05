# ROBAT launch updates

The public target is **COMING DECEMBER 2026 — OFFICIAL LAUNCH DATE TO BE ANNOUNCED**. The original December 7 date appears only as historical context in the approved announcement and email.

## Admin workflow

Open [ROBAT Admin](https://robatfit.com/admin.html), sign in, and choose **Launch updates**.

1. Edit the website heading, message and sign-off. Leave **Official launch date** empty until it is confirmed. **Publish website announcement** updates the public setting without sending emails. New page loads use that setting, with the undated local default if Supabase is unavailable.
2. Select the **December 2026 launch update** email draft. Review the subject and body. `{{first_name}}` personalizes the greeting, blank lines create paragraphs, and `**text**` adds emphasis. Save any edits, then choose **Preview email**.
3. Tick the admin test confirmation and choose **Send admin test email**. The destination is fixed on the server to the signed-in administrator's email. No customer list is used. Check **Refresh delivery results** and the test inbox.
4. Choose **Check eligible paid customers**. The server verifies each candidate's live Paystack transaction, amount, currency, reference, customer email and refunds. The displayed count is unique email addresses, not order count. Failed verification excludes that order until it can be verified.
5. When the owner explicitly approves customer sending, tick the customer approval checkbox, type `SEND N` using the displayed ready count, and click **Notify Paid Preorder Customers**. Confirmation is valid for 10 minutes and the saved campaign version. Each click sends at most 10 emails, after fresh payment/refund checks. Refresh results and recheck recipients before subsequent batches or retries.
6. When the launch date is confirmed, publish the official date and revise the public announcement. Select **New email update**, write and save a new message appropriate to the confirmed date, preview and test it, then repeat the recipient/approval process. A campaign becomes immutable when customer sending first begins. Do not create a new campaign just to retry the same announcement.

## Eligibility and delivery safeguards

- Only non-test orders marked paid with a preorder item and paid timestamp are candidates. Cancelled orders and orders carrying review flags are excluded. Pending, failed, expired and abandoned checkouts are excluded.
- Paystack must confirm a successful live transaction with exactly matching order reference, amount, currency and customer email. Paystack refund records are checked independently because the existing orders table has no general refund-status field.
- Completed, pending and processing refunds are excluded. Partially refunded orders also require manual review because the payment API does not identify which preorder item was refunded. A customer with a separate eligible paid preorder may still qualify through that order.
- Persistent normalized-email uniqueness prevents multiple customer emails for the same campaign, including customers with multiple paid orders. Claiming is transactional, with a lease to prevent concurrent sends. The original personalized payload is preserved for retries.
- `accepted` means Resend accepted the request. `delivered` requires provider confirmation. `failed` represents a rejected send that can be retried after correcting the cause. `unknown` means the provider outcome was uncertain. `bounced` requires manual address/provider review and is never automatically resent.
- Unknown or interrupted sends may be retried with the original idempotency key for 23 hours. Older uncertain sends are blocked for manual verification in Resend, allowing margin inside [Resend's 24-hour idempotency period](https://resend.com/docs/dashboard/emails/idempotency-keys). Confirm the old message was never accepted before any manual remediation. Never reset an accepted log to force a resend.
- Delivery refresh uses [Resend's retrieve-email endpoint](https://resend.com/docs/api-reference/emails/retrieve-email). If the existing API key has send-only permissions, accepted sends remain visible but delivery confirmation requires checking the Resend dashboard or a suitable server-side key. No credentials belong in browser files.
- Saving drafts, publishing the site, previewing, checking recipients and refreshing delivery results do not send emails. Customer sending is never scheduled or triggered by checkout, payment webhooks, page loads or deployment.

## Backend and verification

Personal-address review copies can also be approved through privileged administration using `launch_review_requests`. These requests contain a fixed recipient, campaign version, greeting, and the hash of a random 256-bit capability that expires after 15 minutes. Only privileged administration can create a request. A transactional claim reuses the same notification log and provider idempotency key on retries. `status_only` checks delivery without sending. Review copies carry `[TEST]` in the subject and never count as customer notifications. `supabase/launch-review-requests.sql` contains the private table and original review claim function.

Following explicit owner approval of a customer send, privileged administration may create an approval with `is_test=false`. This flag defaults to true and cannot be supplied or changed by public callers. The legacy `review` action then rechecks live Paystack payments and refunds for the fixed customer before claiming the normal customer notification. It removes test markings, records the verified order IDs, freezes the campaign, and uses the same per-campaign/customer uniqueness constraint as Admin sending. A new approval cannot bypass an existing customer-send log. The capability grants no Admin access and cannot change the approved recipient, campaign or message. `supabase/launch-approved-customer-emails.sql` adds this explicitly approved customer path.

`supabase/launch-notifications.sql` adds private campaign, audience-confirmation and notification-log tables, enables RLS, and grants access only to the service role. The Edge Function validates the bearer token through Supabase Auth and checks the existing admins table before any action. Public clients can read only the approved announcement through the existing public settings policy.

The function reuses the existing server-side `PAYSTACK_SECRET_KEY`, `RESEND_API_KEY`, `RECEIPT_FROM`, `RECEIPT_REPLY_TO`, `SITE_URL`, and optional `EXTRA_ALLOWED_ORIGINS`. Payment/order/stock records are read only by this system. Customer addresses and payment references are never returned in the public announcement API or included in analytics events.

Run `node scripts/test-launch-notifications.cjs` for fixture-only eligibility, refund, authorization, escaping, duplicate-recipient and send-gate checks. All external requests in this test are mocked. Run `node scripts/build-pages.cjs --check` to verify generated route entry points. Database claim/deduplication tests should run inside a transaction that is rolled back. The live test-email feature needs a signed-in admin session; it must never be replaced by a customer bulk send.

The main edited files are `config.js`, `launch.js`, `script.js`, `styles.css`, `index.html`, `order-status.js`, `order-status.html`, `admin.js`, `admin.css`, `admin.html`, `supabase/schema.sql`, `supabase/config.toml`, `supabase/launch-notifications.sql`, `supabase/functions/launch-notifications/index.ts`, `supabase/functions/launch-notifications/model.ts`, and `scripts/test-launch-notifications.cjs`. Static route `index.html` files and `sitemap.xml` are generated by the existing page builder, including the new `/launch-update/` route.
