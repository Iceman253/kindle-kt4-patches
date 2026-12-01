/* KT4 Patches app (kt4-patches, written by Claude). Runs in the Kindle's own web app engine (mesquite).
 * It can't run anything itself: it asks the app's local server (started by "KT4 Patches.sh", 127.0.0.1 only) through
 * <script> requests that carry this session's secret (session.js: KT4_PORT, KT4_SECRET). Plain ES5 for the Kindle's
 * old WebKit. */
/* the Kindle API object: looked up at each use (its parts are filled in after the page loads) */
function KK() { return window.kindle || (window.top && window.top.kindle) || null; }

var OPTS = {
    home: { t: "Patch the home screen", s: "Home screen patch",
        d: "Removes ads and recommendations from the home screen, and the ‘register your Kindle’ and ‘collection not synced’ pop-ups." },
    bar: { t: "Hide the bottom Home / Library bar", s: "Bottom bar hidden",
        d: "The Library gets the whole screen, and the Kindle always opens the Library." },
    library: { t: "Open the Library instead of Home", s: "Opens the Library",
        d: "At start and with the Home button." },
    store: { t: "Remove the store button", s: "Store button removed",
        d: "The cart button goes, and the ‘Search Kindle’ bar gets wider." },
    /* the ⋮ menu at the top right of Home and the Library: y = hidden (the page shows a tick when an item is SHOWN) */
    menu_lists: { t: "Your Lists", s: "⋮ menu: Your Lists", m: 1, d: "Your Amazon lists (such as your Wish List)." },
    menu_goodreads: { t: "Goodreads", s: "⋮ menu: Goodreads", m: 1, d: "Opens Goodreads (shelves, updates)." },
    menu_kids: { t: "Amazon Kids", s: "⋮ menu: Amazon Kids", m: 1, d: "Switch to or set up an Amazon Kids profile." },
    menu_browser: { t: "Web Browser", s: "⋮ menu: Web Browser", m: 1, d: "The Kindle’s web browser." },
    menu_household: { t: "Household Sharing", s: "⋮ menu: Household Sharing", m: 1, d: "Amazon Household: profiles and book sharing with family." },
    menu_settings: { t: "Settings", s: "⋮ menu: Settings", m: 1,
        d: "All settings. If you hide it, open them from the pull-down at the top of the screen (All Settings)." },
    menu_legal: { t: "Legal", s: "⋮ menu: Legal", m: 1, d: "Legal notices and terms." },
    menu_collection: { t: "Create a Collection", s: "⋮ menu: Create a Collection", m: 1, d: "Makes a new collection." },
    metrics: { t: "Turn off usage metrics", s: "Usage metrics off", r: 1,
        d: "Stops Amazon’s metrics and diagnostics programs, blocks their servers and makes the metrics library do nothing. Reading, syncing and downloads keep working." },
    framework: { t: "Patch the Java framework (advanced)", s: "Framework patch", r: 1,
        d: "The framework’s own metrics do nothing, device details are scrubbed from Amazon requests, and Audible’s listening statistics are refused. Goes back to stock by itself if the framework fails to start twice." },
    trim: { t: "Also turn off 6 framework services", s: "6 framework services off", r: 1,
        d: "Prime Reading / Read Now offers, upsell, cloud messaging, version reporting, UI test bridge. Leave this on No if you use Kindle Unlimited or Prime Reading." },
    goodreads: { t: "Allow Goodreads", s: "Goodreads allowed",
        d: "Want to Read shelf, ratings, Goodreads in book details. No = blocked." },
    audible: { t: "Allow Audible", s: "Audible allowed",
        d: "Audiobooks over Bluetooth, Audible offers. No = blocked." },
    dark: { t: "Dark mode", s: "Dark mode", r: 1,
        d: "White text on black, for the whole Kindle, and it stays on after a restart. This model has no night-mode screen waveforms, so Yes also installs the small fix that makes dark mode use the normal ones. No: light mode, and the screen library goes back to stock." },
    koplugin: { t: "Kindle-style home screen in KOReader", s: "KOReader home screen plugin",
        d: "A cover grid and search bar for KOReader’s file browser. Can be switched off in KOReader." },
    konight: { t: "KOReader follows its own Night mode", s: "KOReader follows its own Night mode",
        d: "KOReader’s Night mode and the Kindle’s dark mode share one hardware switch on this model. With this, KOReader always starts in its own Night mode setting and gives the Kindle back its own dark/light mode when it closes." },
    /* not a question: every build installs these when KOReader is there; only "Undo everything" removes them */
    kofix: { t: "KOReader fixes", s: "KOReader fixes (no “Application Error” when started from KUAL, SSH key-only)",
        d: "" },
    koboot: { t: "Start straight into KOReader", s: "Start straight into KOReader", r: 1,
        d: "Yes: the Kindle starts in KOReader, and Amazon’s interface and Java framework don’t load at all. Because none of it is loaded, opening the Kindle interface (by exiting KOReader) is slow: about a minute, as it starts from scratch. The next restart goes to KOReader again. No: the normal Kindle interface." }
};
var MENU = ["menu_lists", "menu_goodreads", "menu_kids", "menu_browser", "menu_household", "menu_settings", "menu_legal",
            "menu_collection"];
var KEYS = ["home", "bar", "library", "store"].concat(MENU).concat(["metrics", "framework", "trim", "goodreads", "audible", "dark",
            "koplugin", "konight", "koboot", "kofix"]);
var RECOMMENDED = { home: "y", bar: "y", library: "y", store: "y", metrics: "y", goodreads: "y", audible: "y",
                    konight: "y" };
/* stock answers: what "Undo everything" picks (every change back to stock, Goodreads and Audible allowed) */
var STOCK = { home: "n", menu_lists: "n", menu_goodreads: "n", menu_kids: "n", menu_browser: "n", menu_household: "n",
              menu_settings: "n", menu_legal: "n", menu_collection: "n", metrics: "n", framework: "n", trim: "n", goodreads: "y", audible: "y", dark: "n",
              koplugin: "n", konight: "n", koboot: "n", kofix: "n" };
var PAGES = ["about", "home", "menu", "privacy", "services", "koreader", "build"];

var cur = null, want = {}, page = 0;
var stateTok = "", stateTimer = null, stateTries = 0;
var building = false, buildTok = null, progTimer = null, lastProg = null;

function $(id) { return document.getElementById(id); }
function esc(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }
function token() { return String(Math.floor(Math.random() * 900000000) + 100000000); }
var noServer = false;
/* call("state", "t=123") loads http://127.0.0.1:PORT/state?s=SECRET&t=123 as a script; its answer calls back */
function call(path, args, onerror) {
    if (typeof KT4_PORT === "undefined") { noServer = true; render(); return; }
    var sc = document.createElement("script");
    sc.src = "http://127.0.0.1:" + KT4_PORT + "/" + path + "?s=" + KT4_SECRET + "&" + args + "&_=" + new Date().getTime();
    sc.onload = function () { if (sc.parentNode) sc.parentNode.removeChild(sc); };
    sc.onerror = function () { if (sc.parentNode) sc.parentNode.removeChild(sc); if (onerror) onerror(); };
    document.body.appendChild(sc);
}

/* ---- rules ---- */
function shown(k) {
    if (!cur) return false;
    if (k === "bar" || k === "store" || OPTS[k].m) return want.home === "y";
    if (k === "library") return want.home === "y" && want.bar === "n";
    if (k === "trim") return want.framework === "y";
    if (k === "koplugin" || k === "konight" || k === "koboot") return cur.koreader === "y";
    return true;
}
function blocked(k) {   // reason the option can't be changed, or ""
    if (!cur) return "";
    if ((k === "home" || k === "bar" || k === "library" || k === "store" || OPTS[k].m) && cur.home_ok !== "1")
        return "The home app file was changed by something else, so this is left alone.";
    if (k === "metrics" && cur.metrics_ok !== "1") return "The metrics library was changed by something else, so this is left alone.";
    if ((k === "framework" || k === "trim") && cur.framework_ok !== "1")
        return "This Kindle’s framework isn’t the stock 5.18.1.1.1 one, so this can’t be installed.";
    if (k === "dark" && cur.darkfix_ok !== "1") return "The display library was changed by something else, so this is left alone.";
    if (k === "koboot" && cur.koboot_conflict === "1")
        return "Another KOReader autostart is installed (e.g. the KOReader-on-boot extension). Turn that off first.";
    return "";
}
function changes() {
    var out = [];
    if (!cur) return out;
    for (var i = 0; i < KEYS.length; i++) {
        var k = KEYS[i];
        if (!shown(k) || blocked(k)) continue;
        if (want[k] !== cur[k] || (cur.home === "n" && want.home === "y" && (k === "bar" || k === "library" || k === "store"))) {
            if (k === "library" && want.bar === "y") continue;
            out.push({ k: k, v: want[k] });
        }
    }
    return out;
}
function needsRestart(ch) {
    for (var i = 0; i < ch.length; i++) if (OPTS[ch[i].k].r) return true;
    return false;
}

/* ---- rendering ---- */
var CHK = '<span class="chk"></span>';
/* the chosen button is always white on the screen: dark mode inverts the whole screen, so the colours swap then */
var LEGEND = '<p class="legend">Your choice is the <span class="key">' + CHK + 'white</span> button. Tap the other one to change it.</p>';
var recPicked = false, beforeRec = null;   // the first page's button: white only after it was tapped
/* something from kt4-patches is installed: the first page offers "Undo everything" instead of the recommended picks */
function patched() {
    if (!cur) return false;
    for (var k in STOCK) if (cur[k] !== undefined && !blocked(k) && cur[k] !== STOCK[k]) return true;
    return false;
}
function preset() { return patched() ? STOCK : RECOMMENDED; }
function isRecommended() {   // the picks match the first page's preset
    if (!cur) return false;
    var P = preset();
    for (var k in P) if (!blocked(k) && (shown(k) || P === STOCK) && cur[k] !== undefined && want[k] !== P[k]) return false;
    return true;
}
function optHtml(k, sub) {
    var why = blocked(k), v = want[k];
    var h = '<div class="opt' + (sub ? " sub" : "") + '"><div class="row"><div class="title">' + esc(OPTS[k].t) + "</div>";
    h += '<div class="yn' + (why ? " disabled" : "") + '">';
    h += '<button class="' + (v === "y" ? "sel" : "") + '" onclick="pick(\'' + k + '\',\'y\')">' + (v === "y" ? CHK : "") + "Yes</button>";
    h += '<button class="' + (v === "n" ? "sel" : "") + '" onclick="pick(\'' + k + '\',\'n\')">' + (v === "n" ? CHK : "") + "No</button></div></div>";
    h += '<div class="desc">' + esc(OPTS[k].d) + "</div>";
    if (why) h += '<div class="why">' + esc(why) + "</div>";
    return h + "</div>";
}
function pageHtml(id) {
    var h = "";
    if (id === "about") {
        h += "<h1>KT4 Patches</h1>";
        h += '<p class="small">For a <b>jailbroken</b> Kindle 10th generation (2019, “KT4”) on firmware <b>5.18.1.1.1</b>.' +
             (cur ? " Installer " + esc(cur.version) + (cur.source === "downloaded" ? " (downloaded)" : " (came with the app)") + "." : "") + "</p>";
        h += "<p>Pick Yes or No for each change on the next pages, then tap <b>Build</b>. Build:</p><ol>" +
             "<li>gets the latest version from GitHub (over Wi-Fi; without it, it uses the copy that came with the app),</li>" +
             "<li>saves a full backup of every file it may change to <b>kt4-patches-backups</b> on the Kindle’s storage (and stops if there isn’t room),</li>" +
             "<li>applies your choices (No puts that part back to stock),</li>" +
             "<li>restarts the Kindle if a change needs it.</li></ol>";
        h += '<p class="small">Nothing from Amazon’s firmware is included: patched files are rebuilt on your Kindle from its own copies. ' +
             "Every pick starts at what is installed now.</p>";
        h += '<p class="small"><b>Written entirely by AI</b> (Claude), and tested on one Kindle 10th gen on 5.18.1.1.1. Use at your own risk. ' +
             "Home-screen patches build on KPP_Patch by Sighery and notmarek. github.com/Iceman253/kindle-kt4-patches</p>";
        var rec = recPicked && isRecommended(), undo = patched();
        if (!rec) recPicked = false;
        if (undo) h += '<p class="small">Changes from KT4 Patches are installed. Change single settings on the next pages, or put everything back:</p>';
        h += '<button id="recbtn" class="' + (rec ? "sel" : "") + '" onclick="recommended()">' + (rec ? CHK : "") +
             (undo ? (rec ? "Everything set back to stock" : "Undo everything (back to stock)")
                   : (rec ? "Recommended settings picked" : "Pick the recommended settings")) + "</button>";
        if (rec) h += '<p class="small">' + (undo ? "Tap <b>Build</b> to put every change back to stock (the Kindle restarts). " : "Tap <b>Next</b> to see each page, or <b>Build</b> to apply. ") +
                      "Tap the button again to undo.</p>";
        else if (!undo && isRecommended()) h += '<p class="small">Your picks already match the recommended settings.</p>';
        if (!cur) h += '<p class="status" id="loading">' + esc(loadingText()) + "</p>";
        return h;
    }
    if (!cur && id !== "build") return "<h2>" + esc(titleOf(id)) + '</h2><p class="status">' + esc(loadingText()) + "</p>";
    if (id === "home") {
        h += "<h2>Home screen</h2>" + LEGEND + optHtml("home");
        if (shown("bar")) h += optHtml("bar", 1);
        if (shown("library")) h += optHtml("library", 1);
        if (shown("store")) h += optHtml("store", 1);
        if (want.home === "n") h += '<p class="small">No = Amazon’s stock home screen.</p>';
        h += optHtml("dark");
    } else if (id === "menu") {
        h += "<h2>The ⋮ menu</h2>";
        h += '<p class="small">The <b>⋮</b> button at the top right of the Home page and the Library opens this menu. ' +
             "<b>Ticked</b> items stay in the menu; untick one to take it out. Only the menu entry goes: the feature itself isn’t changed.</p>";
        if (want.home !== "y") h += '<div class="note">This needs <b>Patch the home screen</b> on Yes (previous page).</div>';
        else if (blocked("menu_lists")) h += '<div class="why">' + esc(blocked("menu_lists")) + "</div>";
        else {
            h += '<div class="mlist">';
            for (var j = 0; j < MENU.length; j++) h += menuHtml(MENU[j]);
            h += "</div>";
        }
    } else if (id === "privacy") {
        h += "<h2>Privacy</h2>" + LEGEND + optHtml("metrics") + optHtml("framework");
        if (shown("trim")) h += optHtml("trim", 1);
    } else if (id === "services") {
        h += "<h2>Goodreads and Audible</h2>";
        h += '<div class="note">Both sign in with your Amazon account and send what their features need (Goodreads: your shelves and ratings; Audible: which of your books have audiobooks). ';
        if (want.metrics === "y" && want.framework === "y")
            h += "With metrics off and the framework patch on, their usage reporting is stripped, including Audible’s listening statistics. Allowing them lets no other Amazon traffic through.";
        else
            h += "<b>Note:</b> their usage reporting is only fully stripped with <b>both</b> ‘Turn off usage metrics’ and the framework patch on (Privacy page). Without the framework patch, Audible sends listening statistics when an audiobook plays.";
        h += "</div>" + LEGEND + optHtml("goodreads") + optHtml("audible");
    } else if (id === "koreader") {
        h += "<h2>KOReader</h2>";
        if (cur.koreader !== "y") h += "<p>KOReader isn’t installed, so there is nothing to set here.</p>";
        else h += LEGEND + optHtml("koplugin") + optHtml("konight") + optHtml("koboot");
    } else if (id === "build") {
        h += "<h2>Build</h2>" + buildHtml();
    }
    return h;
}
function menuHtml(k) {   // a checkbox row; want[k] === "y" means hidden
    var shownNow = want[k] !== "y";
    var h = '<div class="mopt" onclick="toggleMenu(\'' + k + '\')"><div class="cb">' + (shownNow ? '<div class="tick"></div>' : "") + "</div>" +
            '<div class="title">' + esc(OPTS[k].t) + '</div><div class="desc">' + esc(OPTS[k].d) + "</div>";
    return h + "</div>";
}
function titleOf(id) {
    return { menu: "The ⋮ menu", home: "Home screen", privacy: "Privacy", services: "Goodreads and Audible", koreader: "KOReader", build: "Build" }[id] || "";
}
function loadingText() {
    if (noServer) return "The app’s helper isn’t running (it stops after 2 hours). Close this and open KT4 Patches from the Library again.";
    return "Reading the Kindle’s current settings…";
}
function buildHtml() {
    var h = "";
    if (building || lastProg) {
        var p = lastProg;
        var st = "Starting…";
        if (p) {
            if (p.stage === "download") st = "Getting the latest version…";
            else if (p.stage === "install") st = "Backing up and installing… (don’t turn the Kindle off)";
            else if (p.result === "restart") st = "Done. The Kindle restarts in a few seconds.";
            else if (p.result === "ok") st = "Done. No restart needed.";
            else if (p.result === "nochange") st = "Done. Nothing needed changing.";
            else if (p.result === "nospace") st = "Stopped: not enough free space for the backup. Nothing was changed. Free some space and try again.";
            else if (p.result === "error") st = "Something went wrong (see below). Nothing after the error was changed; the backup and the log (kt4-patches.log) are on the Kindle’s storage.";
        }
        h += '<p class="status">' + esc(st) + "</p>";
        var lines = p ? p.log.slice(-20) : [];
        h += '<div id="log">' + esc(lines.join("\n")) + "</div>";
        if (p && p.done && p.result !== "restart")
            h += '<button id="bigbtn" onclick="afterBuild()">Back to the settings</button>';
        return h;
    }
    if (!cur) return '<p class="status">' + esc(loadingText()) + "</p>";
    var ch = changes();
    if (!ch.length) {
        h += "<p>Nothing to change: every pick matches what is installed now.</p>";
        h += '<p class="small">Build anyway re-applies these settings with the latest version (after a backup). That also repairs ' +
             "anything a firmware update or another tool put back. To change something, go back to the earlier pages.</p>";
        h += '<button id="bigbtn" onclick="startBuild()">Build anyway</button>';
        return h;
    }
    h += "<p>These will change:</p><ul class=\"changes\">";
    for (var i = 0; i < ch.length; i++) h += "<li>" + esc(OPTS[ch[i].k].s) + ": <b>" +
        (OPTS[ch[i].k].m ? (ch[i].v === "y" ? "Hidden" : "Shown") : (ch[i].v === "y" ? "Yes" : "No")) + "</b></li>";
    h += "</ul>";
    var rs = needsRestart(ch);
    h += '<p class="small">First a full backup is saved to kt4-patches-backups. ' +
         (rs ? "The Kindle restarts at the end (about a minute)." : "No restart is needed for these.") + "</p>";
    if (cur.free_mb !== undefined && +cur.free_mb < 20) h += '<div class="note">Only ' + esc(cur.free_mb) + " MB free: the backup may not fit, and then nothing is changed.</div>";
    h += '<button id="bigbtn" onclick="startBuild()">' + (rs ? "Build and restart" : "Build") + "</button>";
    return h;
}
var shownPage = -1;
function onPage() { var d = $("pages").childNodes; return d.length > page ? d[page] : null; }
function render() {
    var c = $("pages"), h = "", old = onPage(), keep = old && shownPage === page ? old.scrollTop : 0;
    for (var i = 0; i < PAGES.length; i++) h += '<div class="page' + (i === page ? " on" : "") + '">' + pageHtml(PAGES[i]) + "</div>";
    c.innerHTML = h;
    var now = onPage(); if (now) now.scrollTop = keep;   // same page: stay where it was scrolled to; a new page starts at the top
    shownPage = page;
    $("pageno").innerHTML = (page + 1) + " / " + PAGES.length;
    $("back").className = "navbtn" + (page === 0 || building ? " hidden" : "");
    $("next").className = "navbtn" + (page === PAGES.length - 1 || building ? " hidden" : "");
    $("build").className = "navbtn primary" + (page === PAGES.length - 1 ? " hidden" : "");
}

/* ---- actions ---- */
function pick(k, v) {
    if (building || !cur || blocked(k)) return;
    want[k] = v;
    if (k === "bar" && v === "y") want.library = "y";
    render();
}
function toggleMenu(k) {
    if (building || !cur || blocked(k) || want.home !== "y") return;
    want[k] = want[k] === "y" ? "n" : "y";
    render();
}
function recommended() {
    if (!cur || building) return;
    var k;
    if (recPicked && isRecommended() && beforeRec) { want = beforeRec; beforeRec = null; recPicked = false; }   // tap again: undo
    else {
        var P = preset();
        beforeRec = {}; for (k in want) beforeRec[k] = want[k];
        for (k in P) if (!blocked(k) && cur[k] !== undefined) want[k] = P[k];
        recPicked = true;
    }
    render();
}
function go(d) {
    if (building) return;
    page = Math.max(0, Math.min(PAGES.length - 1, page + d));
    render();
}
function startBuild() {
    if (building || !cur) return;
    var args = [];
    for (var i = 0; i < KEYS.length; i++) if (want[KEYS[i]] === "y" || want[KEYS[i]] === "n") args.push(KEYS[i] + "." + want[KEYS[i]]);
    buildTok = token();
    building = true; lastProg = null;
    render();
    call("build", "t=" + buildTok + "&a=" + args.join(","), function () { noServer = true; building = false; render(); });
}
/* the server refused this page's secret: the page is from an earlier session. Reload once to get the new one. */
var sessionReloaded = false;
window.kt4Denied = function () {
    if (sessionReloaded) { clearTimeout(stateTimer); noServer = true; render(); return; }
    sessionReloaded = true;
    var sc = document.createElement("script");   // the launcher wrote a new session.js; load it (not from the cache)
    sc.src = "session.js?r=" + new Date().getTime();
    sc.onload = function () { readState(); };
    sc.onerror = function () { noServer = true; render(); };
    document.body.appendChild(sc);
};
window.kt4Started = function (t) {
    if (t === "busy") buildTok = null;   // one was already running: show that one
    pollProgress();
};
function pollProgress() {
    clearTimeout(progTimer);
    progTimer = setTimeout(function () {
        call("progress", "t=0", null);
        if (building) pollProgress();
    }, 2000);
}
window.kt4Progress = function (p) {
    if (!p || !building || (buildTok && p.token !== buildTok)) return;
    var old = lastProg ? lastProg.log.join("\n") + lastProg.stage + lastProg.done : "";
    lastProg = p;
    if (p.done) { clearTimeout(progTimer); if (p.result === "restart") building = true; }
    if (old !== p.log.join("\n") + p.stage + p.done) render();   // e-ink: redraw only when something changed
};
function afterBuild() {
    building = false; lastProg = null; cur = null; page = 0;
    render();
    readState();
}
function readState() {
    stateTok = token(); stateTries = 0;
    clearTimeout(stateTimer);
    var ask = function () {
        if (cur && cur.token === stateTok) return;
        stateTries++;
        call("state", "t=" + stateTok, function () { noServer = true; render(); });
        if (stateTries < 4) stateTimer = setTimeout(ask, 20000);   // ask again if no answer (it takes a few seconds)
        else stateTimer = setTimeout(function () { if (!(cur && cur.token === stateTok)) { noServer = true; render(); } }, 30000);
    };
    ask();
}
window.kt4State = function (s) {
    if (s.token !== stateTok || (cur && cur.token === stateTok)) return;
    cur = s; recPicked = false; beforeRec = null;
    document.body.className = s.dark === "y" ? "dk" : "";
    want = {};
    if (s.darkfix !== "y") s.dark = "n";   // dark mode counts as set up only with its fix (Yes installs it)
    for (var i = 0; i < KEYS.length; i++) if (s[KEYS[i]] !== undefined) want[KEYS[i]] = s[KEYS[i]];
    if (s.kofix !== undefined && s.koreader === "y") want.kofix = "y";   // part of every build
    noServer = false;
    if (s.busy === "1") {   // a build is still running (the app was reopened): show its progress
        building = true; buildTok = null; page = PAGES.length - 1; pollProgress();
    }
    render();
};

function chrome() {
    var K = KK();
    if (!K || !K.messaging) return;
    try {
        if (K.chrome && K.chrome.isDecanterChromeEnabled) {
            K.messaging.sendMessage("com.lab126.chromebar", "configureChrome", {
                appId: "com.iceman253.kt4patches",
                topNavBar: { template: "title", title: "KT4 Patches",
                    buttons: [{ id: "KPP_CLOSE", state: "enabled", handling: "system" }] } });
        } else {
            K.messaging.sendMessage("com.lab126.pillow", "configureChrome", {
                appId: "com.iceman253.kt4patches",
                searchBar: { clientParams: { profile: { name: "default", buttons: [{ id: "menu", state: "enabled", handling: "system" }] } } } });
        }
    } catch (e) {}
}

$("back").onclick = function () { go(-1); };
$("next").onclick = function () { go(1); };
$("build").onclick = function () { if (!building) { page = PAGES.length - 1; render(); } };
/* A page longer than the screen scrolls with a swipe. Done here rather than left to the browser: the Kindle's old
   WebKit doesn't reliably scroll a box (rather than the whole page) by touch. A tap that doesn't move still taps. */
(function () {
    var box = null, y0 = 0, top0 = 0, moved = false;
    document.addEventListener("touchstart", function (e) {
        box = onPage();
        if (!box || box.scrollHeight <= box.clientHeight || !e.touches.length) { box = null; return; }
        y0 = e.touches[0].clientY; top0 = box.scrollTop; moved = false;
    }, false);
    document.addEventListener("touchmove", function (e) {
        if (!box || !e.touches.length) return;
        var dy = e.touches[0].clientY - y0;
        if (!moved && Math.abs(dy) < 12) return;
        moved = true; e.preventDefault();
        box.scrollTop = top0 - dy;
    }, false);
})();

var K0 = KK();
if (K0 && K0.appmgr) {
    /* shown again: always start over at the first page, with the picks set to what is installed (settings come from
       the server's cache, so this is quick) */
    K0.appmgr.ongo = function () {
        chrome();
        if (!building) { cur = null; want = {}; page = 0; recPicked = false; beforeRec = null; render(); readState(); }
    };
    K0.appmgr.onleave = function () { clearTimeout(stateTimer); };
}
chrome();
render();
readState();
