import { SUBJECT, BODY, normalizeEmail, candidate, confirmedPayment, refundClear, emailPayload } from "./model.ts";

const URL_BASE = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const PAYSTACK = Deno.env.get("PAYSTACK_SECRET_KEY") || "";
const RESEND = Deno.env.get("RESEND_API_KEY") || "";
const FROM = Deno.env.get("RECEIPT_FROM") || "";
const REPLY = Deno.env.get("RECEIPT_REPLY_TO") || "info@robatfit.com";
const SITE = (Deno.env.get("SITE_URL") || "https://robatfit.com").replace(/\/+$/,"");
const serviceHeaders = {apikey:SERVICE,Authorization:`Bearer ${SERVICE}`,"Content-Type":"application/json"};
async function db(path: string,method="GET",body?: unknown){
  const r = await fetch(`${URL_BASE}/rest/v1/${path}`,{method,headers:{...serviceHeaders,Prefer:"return=representation"},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(15000)});
  if(!r.ok){ throw new Error("Database request failed. Reload and try again."); }
  return r.status===204?null:await r.json();
}
async function rpc(name: string,args: any){return db(`rpc/${name}`,"POST",args);}
async function all(path: string){
  const rows:any[]=[];
  for(let offset=0;;offset+=500){const batch=await db(path+`&limit=500&offset=${offset}`);rows.push(...batch);if(batch.length<500){return rows;}}
}
async function gateway(path: string){
  if(!PAYSTACK){throw new Error("Paystack verification is not configured.");}
  const r=await fetch("https://api.paystack.co/"+path,{headers:{Authorization:`Bearer ${PAYSTACK}`},signal:AbortSignal.timeout(12000)});
  const j=await r.json();if(!r.ok||j.status!==true){throw new Error("Paystack verification unavailable.");}return j;
}
async function audience(){
  const orders=await all("orders?select=id,customer_name,customer_email,payment_status,is_test,fulfilment_status,review_flag,paid_at,paystack_reference,total_ngn,currency,order_items(is_preorder)&payment_status=eq.paid&is_test=eq.false&order=created_at.asc");
  const recipients=new Map<string,any>();const excluded:Record<string,number>={};let errors=0;
  for(const o of orders){
    if(!candidate(o)){excluded.order_status=(excluded.order_status||0)+1;continue;}
    try{
      const t=(await gateway("transaction/verify/"+encodeURIComponent(o.paystack_reference))).data;
      if(!confirmedPayment(o,t)){excluded.payment_mismatch=(excluded.payment_mismatch||0)+1;continue;}
      const refunds:any[]=[];
      for(let page=1;;page++){
        const batch=await gateway(`refund?transaction=${encodeURIComponent(t.id)}&perPage=100&page=${page}`);
        if(!Array.isArray(batch.data)){throw new Error("Refund verification unavailable.");}
        // Reject unexpected API data rather than assuming the filter was applied.
        if(batch.data.some((r:any)=>String(typeof r.transaction==="object"?r.transaction?.id:r.transaction)!==String(t.id))){throw new Error("Refund filter mismatch.");}
        refunds.push(...batch.data);if(batch.data.length<100){break;}
      }
      if(!refundClear(refunds)){excluded.refund_review=(excluded.refund_review||0)+1;continue;}
      const email=normalizeEmail(o.customer_email);const prev=recipients.get(email);
      if(prev){prev.order_ids.push(o.id);}else{recipients.set(email,{email,name:o.customer_name,order_ids:[o.id]});}
    }catch(_){errors++;}
  }
  return {recipients:[...recipients.values()],excluded,verification_errors:errors};
}
async function campaign(id: string){
  if(!/^[0-9a-f-]{36}$/i.test(id||"")){throw new Error("Choose a saved email update.");}
  const c=(await db("launch_campaigns?id=eq."+encodeURIComponent(id)))[0];if(!c){throw new Error("Update not found.");}return c;
}
async function logs(id: string){return all("launch_notifications?select=id,email,is_test,status,provider_id,error,retryable,attempts,created_at,first_attempt_at,lease_until&campaign_id=eq."+encodeURIComponent(id)+"&order=created_at.desc");}
function sendable(n:any){
  return !n || (n.retryable && !["accepted","delivered","bounced"].includes(n.status) &&
    (!n.lease_until || Date.parse(n.lease_until)<Date.now()) &&
    !(n.attempts>0 && ["pending","unknown"].includes(n.status) && Date.parse(n.first_attempt_at)<Date.now()-23*3600000));
}
async function deliver(n:any){
  let patch:any;
  try{
    const r=await fetch("https://api.resend.com/emails",{method:"POST",headers:{Authorization:`Bearer ${RESEND}`,"Content-Type":"application/json","Idempotency-Key":"robat-launch-"+n.id},body:JSON.stringify(n.payload),signal:AbortSignal.timeout(20000)});
    const j=await r.json();
    if(r.ok&&j.id){patch={status:"accepted",provider_id:j.id,error:null,retryable:false};}
    else if(r.status>=500 || r.status===409){patch={status:"unknown",error:`Provider response ${r.status}. Retry within 23 hours using this update only.`,retryable:true};}
    else {patch={status:"failed",error:`Provider rejected send (${r.status}). Check Resend configuration before retrying.`,retryable:true};}
  }catch(_){patch={status:"unknown",error:"Provider outcome unknown. Safe retry is available for 23 hours only.",retryable:true};}
  // If this write fails, the lease and original provider idempotency key still protect retries.
  await db("launch_notifications?id=eq."+n.id,"PATCH",{...patch,lease_until:null});
  return {id:n.id,...patch};
}
function validText(v:any,max:number){return typeof v==="string" && v.trim().length>0 && v.length<=max;}

export async function handler(req: Request){
  const origin=req.headers.get("Origin")||"";
  const allowed=[new URL(SITE).origin,...(Deno.env.get("EXTRA_ALLOWED_ORIGINS")||"").split(",").map(x=>x.trim()).filter(Boolean)];
  const cors={"Access-Control-Allow-Origin":allowed.includes(origin)?origin:allowed[0],"Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS","Vary":"Origin","Cache-Control":"no-store"};
  const reply=(body:any,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
  if(req.method==="OPTIONS"){return new Response(null,{headers:cors});}
  if(req.method!=="POST"){return reply({error:"POST required"},405);}
  if(origin&&!allowed.includes(origin)){return reply({error:"Origin not allowed"},403);}
  try{
    const b=await req.json();
    if(b.action==="review"){
      // A private approval binds one recipient and campaign version. Customer
      // approvals also require fresh payment/refund checks and normal deduplication.
      if(!/^[0-9a-f-]{36}$/i.test(b.review_id||"")||!/^[0-9a-f]{64}$/.test(b.review_token||"")){return reply({error:"Invalid review authorization"},403);}
      const hash=[...new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(b.review_token)))].map(x=>x.toString(16).padStart(2,"0")).join("");
      const job=(await db("launch_review_requests?id=eq."+b.review_id+"&token_hash=eq."+hash))[0];
      if(!job||Date.parse(job.expires_at)<=Date.now()){return reply({error:"Review authorization expired or invalid"},403);}
      if(b.status_only===true){
        if(!job.notification_id){return reply({review:true,result:{status:"pending"}});}
        const n=(await db("launch_notifications?id=eq."+job.notification_id+"&select=id,status,provider_id"))[0];
        if(!n){throw new Error("Review log not found.");}
        if(n.provider_id&&n.status==="accepted"){
          const r=await fetch("https://api.resend.com/emails/"+encodeURIComponent(n.provider_id),{headers:{Authorization:`Bearer ${RESEND}`},signal:AbortSignal.timeout(10000)});
          if(!r.ok){return reply({review:true,result:{status:n.status,delivery_check_available:false}});}
          const event=(await r.json()).last_event;
          const status=["delivered","opened","clicked"].includes(event)?"delivered":["bounced","failed","suppressed"].includes(event)?"bounced":"accepted";
          if(status!==n.status){await db("launch_notifications?id=eq."+n.id,"PATCH",{status,error:status==="bounced"?"Provider reported a delivery failure.":null});}
          return reply({review:true,result:{status,delivery_check_available:true}});
        }
        return reply({review:true,result:{status:n.status}});
      }
      if(!RESEND||!FROM){throw new Error("Resend is not configured.");}
      const c=await campaign(job.campaign_id);
      if(c.updated_at!==job.campaign_version){throw new Error("The email changed. Authorize a new review.");}
      const isTest=job.is_test!==false;
      let person={name:job.first_name,email:job.recipient_email,order_ids:[] as string[]};
      if(!isTest){
        const verified=await audience();
        const eligible=verified.recipients.find(p=>p.email===job.recipient_email);
        if(!eligible){throw new Error("The approved customer's payment/refund eligibility could not be confirmed. No email sent.");}
        person=eligible;
      }
      const n=await rpc("launch_claim_approved_email",{p_id:job.id,p_token_hash:hash,p_payload:emailPayload(c,person.name,person.email,FROM,REPLY,SITE,isTest),p_orders:person.order_ids});
      return reply({review:isTest,result:n?await deliver(n):{status:"already_claimed"}});
    }
    const auth=req.headers.get("Authorization")||"";
    if(!auth.startsWith("Bearer ")){return reply({error:"Admin sign-in required"},401);}
    const ar=await fetch(URL_BASE+"/auth/v1/user",{headers:{apikey:SERVICE,Authorization:auth},signal:AbortSignal.timeout(10000)});
    if(!ar.ok){return reply({error:"Admin session expired"},401);}
    const user=await ar.json();const email=normalizeEmail(user.email);
    if(!user.id||!email||!(await db("admins?email=eq."+encodeURIComponent(email)+"&select=email")).length){return reply({error:"Admin access required"},403);}
    if(b.action==="load"){
      return reply({campaigns:await db("launch_campaigns?select=*&order=created_at.desc"),defaults:{subject:SUBJECT,body:BODY},configured:!!(RESEND&&FROM),test_recipient:email});
    }
    if(b.action==="save_announcement"){
      const u=b.announcement;
      if(!u||!validText(u.heading,200)||!validText(u.body,12000)||!validText(u.signoff,200)||typeof u.enabled!=="boolean"){throw new Error("Check announcement fields.");}
      if(u.officialDate && (!/^\d{4}-\d{2}-\d{2}$/.test(u.officialDate)||!Number.isFinite(Date.parse(u.officialDate))||new Date(u.officialDate).toISOString().slice(0,10)!==u.officialDate)){throw new Error("Enter a valid confirmed date or leave it empty.");}
      const value={heading:u.heading.trim(),body:u.body.trim(),signoff:u.signoff.trim(),enabled:u.enabled,officialDate:u.officialDate||null};
      await fetch(URL_BASE+"/rest/v1/settings?on_conflict=key",{method:"POST",headers:{...serviceHeaders,Prefer:"resolution=merge-duplicates"},body:JSON.stringify({key:"launch_update",value,is_public:true})}).then(r=>{if(!r.ok){throw new Error("Announcement save failed.");}});
      return reply({saved:true});
    }
    if(b.action==="save_campaign"){
      if(!validText(b.name,120)||!validText(b.subject,200)||/[\r\n]/.test(b.subject)||!validText(b.body,12000)){throw new Error("Check email name, subject and body.");}
      const saved=await rpc("launch_save_campaign",{p_id:b.id||null,p_name:b.name.trim(),p_subject:b.subject.trim(),p_body:b.body.trim()});
      return reply({campaign:Array.isArray(saved)?saved[0]:saved});
    }
    const c=await campaign(b.campaign_id);
    if(b.action==="preview"){
      const payload=emailPayload(c,"Customer",email,FROM,REPLY,SITE);
      return reply({subject:c.subject,html:payload.html,text:payload.text});
    }
    if(b.action==="audience"){
      const a=await audience();const history=await logs(c.id);const real=history.filter(n=>!n.is_test);
      const ready=a.recipients.filter(p=>sendable(real.find(n=>n.email===p.email)));
      const snapshot=(await db("launch_audiences","POST",{campaign_id:c.id,campaign_version:c.updated_at,emails:ready.map(p=>p.email),created_by:user.id}))[0];
      return reply({audience_id:snapshot.id,eligible:a.recipients.length,ready:ready.length,already_notified:a.recipients.filter(p=>real.some(n=>n.email===p.email&&["accepted","delivered","bounced"].includes(n.status))).length,blocked:a.recipients.length-ready.length-a.recipients.filter(p=>real.some(n=>n.email===p.email&&["accepted","delivered","bounced"].includes(n.status))).length,excluded:a.excluded,verification_errors:a.verification_errors,expires_at:snapshot.expires_at});
    }
    if(b.action==="test"){
      if(b.confirm!=="SEND ADMIN TEST"){throw new Error("Confirm the admin test email.");}
      if(!RESEND||!FROM){throw new Error("Resend is not configured.");}
      const n=await rpc("launch_claim_notification",{p_campaign:c.id,p_version:c.updated_at,p_email:email,p_payload:emailPayload(c,"Robert",email,FROM,REPLY,SITE,true),p_orders:[],p_test:true});
      return reply({test_recipient:email,result:await deliver(n)});
    }
    if(b.action==="send"){
      if(!RESEND||!FROM){throw new Error("Resend is not configured.");}
      if(!/^[0-9a-f-]{36}$/i.test(b.audience_id||"")){throw new Error("Check recipients first.");}
      const snapshot=(await db("launch_audiences?id=eq."+b.audience_id+"&campaign_id=eq."+c.id+"&created_by=eq."+user.id))[0];
      if(!snapshot||Date.parse(snapshot.expires_at)<Date.now()||snapshot.campaign_version!==c.updated_at||b.confirm!==`SEND ${snapshot.emails.length}`){throw new Error("Confirmation expired or update changed. Check recipients again.");}
      // Revalidate actual payments and refunds immediately before each batch.
      const fresh=await audience();const history=await logs(c.id);
      const ready=fresh.recipients.filter(p=>snapshot.emails.includes(p.email)&&sendable(history.find(n=>!n.is_test&&n.email===p.email)));
      const results=[];
      for(const p of ready.slice(0,10)){
        const current=await campaign(c.id);
        if(current.updated_at!==snapshot.campaign_version){throw new Error("Update changed. Check recipients again.");}
        const n=await rpc("launch_claim_notification",{p_campaign:c.id,p_version:c.updated_at,p_email:p.email,p_payload:emailPayload(c,p.name,p.email,FROM,REPLY,SITE),p_orders:p.order_ids,p_test:false});
        if(n){results.push(await deliver(n));await new Promise(r=>setTimeout(r,600));}
      }
      return reply({results,remaining:Math.max(0,ready.length-10),verification_errors:fresh.verification_errors});
    }
    if(b.action==="results"){
      let history=await logs(c.id);let delivery_check_error=false;
      for(const n of history.filter(n=>n.provider_id&&n.status==="accepted").slice(0,20)){
        try{
          const r=await fetch("https://api.resend.com/emails/"+encodeURIComponent(n.provider_id),{headers:{Authorization:`Bearer ${RESEND}`},signal:AbortSignal.timeout(10000)});
          if(!r.ok){delivery_check_error=true;continue;}const j=await r.json();
          const status=["delivered","opened","clicked"].includes(j.last_event)?"delivered":["bounced","failed","suppressed"].includes(j.last_event)?"bounced":"accepted";
          if(status!==n.status){await db("launch_notifications?id=eq."+n.id,"PATCH",{status,error:status==="bounced"?"Provider reported a delivery failure. Review the address in Resend.":null});}
          await new Promise(r=>setTimeout(r,600));
        }catch(_){delivery_check_error=true;}
      }
      history=await logs(c.id);return reply({history,delivery_check_error});
    }
    return reply({error:"Unknown action"},400);
  }catch(e){return reply({error:e instanceof Error?e.message:"Request failed"},400);}
}
Deno.serve(handler);
