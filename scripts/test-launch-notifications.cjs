/* Fixture-only tests. Every request is mocked; this cannot send a real email. */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const vm = require('node:vm');
const file = name => fs.readFileSync('supabase/functions/launch-notifications/' + name, 'utf8');
async function main(){
  const modelURL = 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(file('model.ts'))).toString('base64');
  const m = await import(modelURL);
  const order = {id:'order-1',payment_status:'paid',is_test:false,fulfilment_status:'new',review_flag:null,paid_at:'2026-12-01',paystack_reference:'verified-reference',customer_name:'Ada Doe',customer_email:'Ada@example.com',total_ngn:1000,currency:'NGN',order_items:[{is_preorder:true}]};
  const transaction = {id:123,status:'success',domain:'live',reference:order.paystack_reference,amount:100000,currency:'NGN',customer:{email:'ada@example.com'},paid_at:'2026-12-01'};
  assert(m.candidate(order));assert(m.confirmedPayment(order,transaction));
  for(const status of ['pending','failed','expired']){assert(!m.candidate({...order,payment_status:status}));}
  for(const change of [{is_test:true},{fulfilment_status:'cancelled'},{review_flag:'late_payment_out_of_stock'},{review_flag:'late_payment_refund_recorded'},{order_items:[{is_preorder:false}]},{paid_at:null},{paystack_reference:''}]){assert(!m.candidate({...order,...change}));}
  for(const change of [{status:'pending'},{status:'failed'},{status:'reversed'},{domain:'test'},{amount:1},{reference:'other'},{currency:'USD'},{customer:{email:'other@example.com'}}]){assert(!m.confirmedPayment(order,{...transaction,...change}));}
  assert(m.refundClear([]));assert(m.refundClear([{status:'failed'}]));
  for(const status of ['processed','pending','processing','needs-attention','unexpected']){assert(!m.refundClear([{status,amount:100000}]));}
  const c={id:'11111111-1111-1111-1111-111111111111',name:'Delay',subject:m.SUBJECT,body:m.BODY,updated_at:'2026-12-01T00:00:00+00:00'};
  const payload=m.emailPayload(c,'<script>alert(1)</script> Doe','ada@example.com','ROBAT <orders@robatfit.com>','info@robatfit.com','https://robatfit.com');
  assert(payload.html.includes('&lt;script&gt;'));assert(!payload.html.includes('<script>'));assert(payload.html.includes('<strong>Our new target is still December 2026</strong>'));
  assert(!payload.text.includes('{{first_name}}'));assert.equal(payload.to.length,1);
  let sends=0, log=[];
  global.Deno={env:{get:k=>({SUPABASE_URL:'https://backend.example',SUPABASE_SERVICE_ROLE_KEY:'server-only',PAYSTACK_SECRET_KEY:'paystack-server',RESEND_API_KEY:'resend-server',RECEIPT_FROM:'ROBAT <orders@robatfit.com>',SITE_URL:'https://robatfit.com'}[k])},serve:()=>{}};
  const respond=(j,status=200)=>new Response(JSON.stringify(j),{status,headers:{'Content-Type':'application/json'}});
  const history=[];
  global.fetch=async(url,options={})=>{
    url=String(url);log.push(url);
    if(url.endsWith('/auth/v1/user')){return respond(options.headers.Authorization==='Bearer admin'?{id:'admin-id',email:'owner@example.com'}:{},options.headers.Authorization==='Bearer admin'?200:401);}
    if(url.includes('/rest/v1/admins?')){return respond([{email:'owner@example.com'}]);}
    if(url.includes('/rest/v1/launch_campaigns?')){return respond([c]);}
    if(url.includes('/rest/v1/orders?')){return respond([order,{...order,id:'order-2',customer_email:' ada@example.com '}]);}
    if(url.includes('/rest/v1/launch_notifications?')){return respond(history);}
    if(url.endsWith('/rest/v1/launch_audiences')&&options.method==='POST'){return respond([{id:'22222222-2222-2222-2222-222222222222',...JSON.parse(options.body),expires_at:new Date(Date.now()+600000).toISOString()}]);}
    if(url.includes('api.paystack.co/transaction/verify/')){return respond({status:true,data:transaction});}
    if(url.includes('api.paystack.co/refund?')){return respond({status:true,data:[]});}
    if(url==='https://api.resend.com/emails'){sends++;return respond({id:'mock-provider-id'});}
    throw new Error('Unexpected external request blocked: '+url);
  };
  const source=stripTypeScriptTypes(file('index.ts')).replace('"./model.ts"',JSON.stringify(modelURL));
  const {handler}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
  async function call(body,token='admin',origin='https://robatfit.com'){
    return handler(new Request('https://backend.example/functions/v1/launch-notifications',{method:'POST',headers:{Authorization:'Bearer '+token,Origin:origin,'Content-Type':'application/json'},body:JSON.stringify(body)}));
  }
  assert.equal((await call({action:'load'},'invalid')).status,401);
  assert.equal((await call({action:'load'},'admin','https://evil.example')).status,403);
  const preview=await(await call({action:'preview',campaign_id:c.id})).json();assert(preview.html.includes('Hi Customer,'));assert.equal(sends,0);
  const audience=await(await call({action:'audience',campaign_id:c.id})).json();assert.equal(audience.eligible,1,'Multiple paid orders must deduplicate by normalized email');assert.equal(audience.ready,1);assert.equal(sends,0);
  history.push({email:'ada@example.com',is_test:false,status:'accepted',retryable:false});
  const repeat=await(await call({action:'audience',campaign_id:c.id})).json();assert.equal(repeat.ready,0);assert.equal(repeat.already_notified,1);
  assert.equal((await call({action:'send',campaign_id:c.id})).status,400);assert.equal(sends,0);
  assert.equal((await call({action:'test',campaign_id:c.id})).status,400);assert.equal(sends,0);
  assert.equal((await call({action:'review',review_id:c.id,review_token:'bad-token'},'invalid')).status,403);assert.equal(sends,0);
  const previousFetch=global.fetch;
  global.fetch=async(url,options={})=>{
    if(String(url).includes('/rest/v1/launch_review_requests?')){return respond([]);}
    return previousFetch(url,options);
  };
  assert.equal((await call({action:'review',review_id:c.id,review_token:'a'.repeat(64)},'invalid')).status,403);assert.equal(sends,0);
  // A privileged job chooses the review destination. Client-supplied recipients
  // cannot redirect it, and the review is always logged separately as a test.
  let reviewPayload, claimed=false, refundBlocked=false;
  const job={id:c.id,campaign_id:c.id,campaign_version:c.updated_at,recipient_email:'owner@example.com',first_name:'Faith',expires_at:new Date(Date.now()+600000).toISOString()};
  global.fetch=async(url,options={})=>{
    url=String(url);
    if(url.includes('/rest/v1/launch_review_requests?')){return respond([job]);}
    if(url.endsWith('/rest/v1/rpc/launch_claim_approved_email')){
      if(claimed){return respond(null);}claimed=true;job.notification_id=c.id;reviewPayload=JSON.parse(options.body).p_payload;
      assert.deepEqual(reviewPayload.to,[job.recipient_email]);
      if(job.is_test===false){assert(!reviewPayload.subject.startsWith('[TEST] '));assert(JSON.parse(options.body).p_orders.length>0);}
      else{assert(reviewPayload.subject.startsWith('[TEST] '));assert(reviewPayload.text.includes('Hi Faith,'));}
      return respond({id:c.id,payload:reviewPayload});
    }
    if(url.includes('api.paystack.co/refund?')&&refundBlocked){return respond({status:true,data:[{transaction:123,status:'processed',amount:100000}]});}
    if(url.includes('/rest/v1/launch_notifications?')&&options.method==='PATCH'){return respond([]);}
    if(url.includes('/rest/v1/launch_notifications?')&&options.method!=='PATCH'){return respond([{id:c.id,status:'accepted',provider_id:'mock-provider-id'}]);}
    if(url==='https://api.resend.com/emails/mock-provider-id'){return respond({last_event:'delivered'});}
    return previousFetch(url,options);
  };
  assert.equal((await(await call({action:'review',review_id:c.id,review_token:'a'.repeat(64),to:'customer@example.com'},'invalid')).json()).result.status,'accepted');
  assert.equal(sends,1);assert.equal((await(await call({action:'review',review_id:c.id,review_token:'a'.repeat(64)},'invalid')).json()).result.status,'already_claimed');assert.equal(sends,1);
  assert.equal((await(await call({action:'review',status_only:true,review_id:c.id,review_token:'a'.repeat(64)},'invalid')).json()).result.status,'delivered');assert.equal(sends,1,'A review delivery check must never resend');
  job.expires_at=new Date(Date.now()-1000).toISOString();
  assert.equal((await call({action:'review',review_id:c.id,review_token:'a'.repeat(64)},'invalid')).status,403);assert.equal(sends,1);
  job.expires_at=new Date(Date.now()+600000).toISOString();job.is_test=false;job.recipient_email='ada@example.com';job.notification_id=null;claimed=false;history.length=0;
  const approved=await(await call({action:'review',review_id:c.id,review_token:'a'.repeat(64),to:'unapproved@example.com'},'invalid')).json();
  assert.equal(approved.review,false);assert.equal(approved.result.status,'accepted');assert.equal(sends,2);
  assert.equal((await(await call({action:'review',review_id:c.id,review_token:'a'.repeat(64)},'invalid')).json()).result.status,'already_claimed');assert.equal(sends,2);
  refundBlocked=true;
  assert.equal((await call({action:'review',review_id:c.id,review_token:'a'.repeat(64)},'invalid')).status,400);assert.equal(sends,2,'Refunded customers must never be sent an approved update');
  // Public content must have no old scheduled date, even in generated route metadata.
  const context=vm.createContext({module:{exports:{}}});
  for(const f of ['config.js','script.js']){vm.runInContext(fs.readFileSync(f,'utf8'),context,{filename:f});}
  assert(context.module.exports.some(p=>p.path==='/launch-update/'));
  for(const p of context.module.exports){assert(!/7 December 2026|2026-12-07/.test(p.description));}
  console.log('Passed eligibility, refund exclusions, payment matching, personalization/XSS, authentication, CORS, deduplication, send gates, scoped review recipient/expiry and route metadata tests. Mock sends: '+sends+'. Real sends: 0.');
}
main().catch(e=>{console.error(e);process.exitCode=1;});
