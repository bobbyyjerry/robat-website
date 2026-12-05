export const SUBJECT = "An Important Update on Your ROBAT GENERA Preorder";
export const BODY = `A PERSONAL MESSAGE FROM ROBAT

Hi {{first_name}},

First, thank you for being one of the first people to believe in ROBAT.

When you placed your preorder for ROBAT GENERA, you became part of something we're building with passion, purpose, and a commitment to quality.

Our original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.

Rather than rush the release, we've decided to adjust our launch schedule so we can deliver the experience we want for everyone who has supported us.

**Our new target is still December 2026**, and we'll announce the confirmed launch date as soon as it's finalized.

Your preorder remains confirmed, and your payment has been successfully received. No additional action or payment is required.

We understand that you've trusted us with your money, and we genuinely appreciate your patience and support.

We'll continue keeping you updated as we move closer to the official release.

Thank you for being part of the beginning.

**The wait will be worth it.**

With appreciation,

**Founder, ROBAT**

**ROBAT — BUILT FOR MORE.**`;

export function normalizeEmail(s: string){ return String(s || "").trim().toLowerCase(); }
export function esc(s: unknown){ return String(s ?? "").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]!)); }
export function candidate(o: any){
  return o.payment_status === "paid" && o.is_test === false && o.fulfilment_status !== "cancelled" && !o.review_flag &&
    !!o.paid_at && !!o.paystack_reference && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizeEmail(o.customer_email)) &&
    (o.order_items || []).some((i: any)=>i.is_preorder === true);
}
export function confirmedPayment(o: any,t: any){
  return t?.status === "success" && t.domain === "live" && t.reference === o.paystack_reference &&
    Number(t.amount) === Number(o.total_ngn)*100 && t.currency === o.currency &&
    normalizeEmail(t.customer?.email) === normalizeEmail(o.customer_email) && !!t.paid_at && !!t.id;
}
export function refundClear(refunds: any[]){
  // Partial or in-progress refunds need human review too: the API cannot tell
  // which preorder item was refunded. Never reassure these customers blindly.
  return refunds.every(r=>["failed","cancelled"].includes(r.status));
}
export function emailPayload(c: any,name: string,email: string,from: string,reply: string,site: string,test=false){
  const first = String(name || "there").trim().split(/\s+/)[0] || "there";
  const body = c.body.replaceAll("{{first_name}}",first);
  const paragraphs = body.split(/\n\s*\n/).map((p: string,i: number)=>
    `<p style="margin:0 0 22px;line-height:1.8;${i===0?"font-size:12px;letter-spacing:2px;font-weight:bold;color:#97512e;":"font-size:15px;"}">${esc(p).replace(/\*\*([^*]+)\*\*/g,"<strong>$1</strong>").replaceAll("\n","<br>")}</p>`).join("");
  const html = `<!doctype html><html lang="en"><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta charset="utf-8"><title>${esc(c.subject)}</title></head><body style="margin:0;background:#efe4cd;color:#2a2013;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#efe4cd;"><tr><td align="center" style="padding:32px 16px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:600px;background:#f6efe0;border:1px solid #d8c9a8;font-family:Helvetica,Arial,sans-serif;color:#2a2013;">
<tr><td style="padding:32px 28px;border-bottom:1px solid #d8c9a8;"><img src="${esc(site)}/images/logo-black.png" width="38" alt="ROBAT logo" style="display:block;margin-bottom:14px;"><span style="font-size:25px;font-weight:800;letter-spacing:4px;">ROBAT</span></td></tr>
<tr><td style="padding:32px 28px;">${test?'<p style="border:1px solid #97512e;padding:12px;font-size:12px;">ADMIN TEST PREVIEW — no customer notification has been sent.</p>':""}${paragraphs}
<p style="margin:30px 0;"><a href="${esc(site)}/" style="display:inline-block;background:#2a2013;color:#efe4cd;text-decoration:none;padding:17px 24px;font-size:12px;letter-spacing:1px;">VISIT ROBAT WEBSITE ↗</a></p>
<p style="border-top:1px solid #d8c9a8;padding-top:22px;font-size:12px;line-height:1.8;color:#5b4b34;">For help with your preorder, cancellation or refund requests, <a href="mailto:info@robatfit.com" style="color:#97512e;">contact ROBAT</a> with your order number. <a href="${esc(site)}/returns-policy/" style="color:#97512e;">Returns &amp; refunds policy</a></p></td></tr>
<tr><td style="padding:20px 28px;border-top:1px solid #d8c9a8;font-size:11px;line-height:1.8;color:#5b4b34;">ROBAT FIT LTD · RC 9863999<br>46, Royal Palm Drive, Ikoyi, Lagos, Nigeria<br>This is an update about your paid preorder.</td></tr></table></td></tr></table></body></html>`;
  return {from,to:[email],reply_to:reply,subject:(test?"[TEST] ":"")+c.subject,html,
    text:(test?"ADMIN TEST PREVIEW\n\n":"")+body.replaceAll("**","")+`\n\nVisit ROBAT Website: ${site}/\n\nSupport, cancellation & refunds: info@robatfit.com | ${site}/returns-policy/`};
}
