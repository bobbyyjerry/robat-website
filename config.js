/* ============================================================
   ROBAT — BUSINESS CONFIGURATION (single source of truth)
   ------------------------------------------------------------
   Every page reads store status, contact details, and policy
   text from this object instead of hardcoding it. Fields marked
   null/placeholder are NOT YET CONFIRMED — do not invent values
   for them. Until they are filled in, the site stays in
   "reservation" mode and the live-checkout code path stays
   disabled (see storeMode below).
   ============================================================ */
var ROBAT_CONFIG = {
  // "catalogue" = browse only, no ordering.
  // "reservation" = customers can request a reservation via WhatsApp;
  //                 this is NOT a completed purchase.
  // "live" = real payment processing is wired up server-side.
  // "live" now means the cart/checkout code is present. Whether customers
  // can actually order is controlled from the admin page (Settings ->
  // "Checkout open") and needs an exchange rate to be set. Payments are
  // verified server-side by Supabase functions (see docs/PAYSTACK-SETUP.md).
  storeMode: "live",

  brand: {
    legalName: "ROBAT FIT LTD",
    registrationNumber: "RC 9863999", // CAC registration number, as supplied by the owner
    tradingName: "ROBAT",
    domain: "robatfit.com",
    address: "46, Royal Palm Drive, Ikoyi, Lagos, Nigeria"
  },

  contact: {
    supportEmail: "info@robatfit.com",
    whatsappNumber: "+234 906 056 9412",
    whatsappNumberIntl: "2349060569412", // digits only, for wa.me links
    instagram: "https://www.instagram.com/robatfit"
  },

  // Prices, stock, colours, shipping fees and the USD->NGN rate are NOT
  // stored in this file any more. They live in the database and are edited
  // from admin.html. Payments are always charged in NGN.
  currency: "NGN",

  // Public connection details for the store backend (Supabase).
  // The publishable key is public by design — it can only do what the
  // database rules allow (read the catalogue). NEVER put a secret or
  // service_role key here.
  supabase: {
    url: "https://gwrgsucqiyhtsfgbfcxz.supabase.co",
    publishableKey: "sb_publishable_48NAIwv9VnqkBKaTGhPdUQ_gdSXhR0p"
  },

  launch: {
    preorderOpensAt: "2026-11-16T00:00:00+01:00",
    fullLaunchDate: null
  },

  shipping: {
    countries: ["Nigeria"], // fees/areas/estimates are edited in the admin page
    rates: null,
    estimates: null
  },

  returns: {
    windowDays: null, // the returns policy text is edited in the admin page
    conditions: null
  },

  payment: {
    provider: "paystack"
  },

  analytics: {
    ga4MeasurementId: "G-C7V7VVRZ6J",
    clarityProjectId: "zg5220pqhq",
    consentRequired: true
  }
};

/* Small helpers so templates don't repeat this logic. */
function robatFormatReleaseDate(date){
  if(!date){ return "Official launch date to be announced"; }
  return new Date(date).toLocaleDateString("en-GB", {
    timeZone:"Africa/Lagos", day:"numeric", month:"long", year:"numeric"
  });
}
/* Prices come from the database now (see store.js); this stays only so
   older template code that calls it cannot break. */
function robatPriceLabel(){ return "See Shop"; }

/* Public defaults also work if the announcement service is unavailable. */
var ROBAT_LAUNCH_UPDATE = {
  enabled: true,
  officialDate: null,
  heading: "A LITTLE MORE TIME. A BETTER ROBAT EXPERIENCE.",
  body: "To everyone who has been waiting for ROBAT GENERA, we have an important update.\n\nOur original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.\n\nAt ROBAT, we're building more than just clothing. We're creating something that represents quality, confidence, and purpose. We want every detail to reflect that vision.\n\nRather than rush the process, we've decided to give ourselves a little more time to prepare for the release.\n\nThe good news is that we're still targeting December 2026 for our official launch.\n\nTo everyone who has supported us and placed a preorder, thank you for believing in ROBAT.\n\nThe wait is almost over.",
  signoff: "ROBAT — BUILT FOR MORE."
};
function robatLaunchStatus(){
  return ROBAT_CONFIG.launch.fullLaunchDate
    ? "GENERA LAUNCHES " + robatFormatReleaseDate(ROBAT_CONFIG.launch.fullLaunchDate).toUpperCase()
    : "COMING DECEMBER 2026 — OFFICIAL LAUNCH DATE TO BE ANNOUNCED";
}
