/* Only public announcement content is fetched here. No customer data. */
(function(){
"use strict";
var cfg = ROBAT_CONFIG.supabase;
var controller = new AbortController();
var timer = setTimeout(function(){ controller.abort(); }, 3000);
window.RobatLaunch = { ready:fetch(cfg.url + "/rest/v1/settings?key=eq.launch_update&select=value", {
  headers:{ apikey:cfg.publishableKey }, signal:controller.signal, cache:"no-store"
}).then(function(r){ if(!r.ok){ throw new Error("unavailable"); } return r.json(); }).then(function(rows){
  var value = rows[0] && rows[0].value;
  if(!value || typeof value.heading !== "string" || typeof value.body !== "string"){ return; }
  var date = value.officialDate;
  if(date != null && (!/^\d{4}-\d{2}-\d{2}$/.test(date) || isNaN(Date.parse(date)))){ return; }
  ROBAT_LAUNCH_UPDATE = value;
  ROBAT_CONFIG.launch.fullLaunchDate = date || null;
}).catch(function(){ /* Keep the safe, undated local defaults. */ }).finally(function(){ clearTimeout(timer); }) };
})();
