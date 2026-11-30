package com.amazon.kindle.restricted.net;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLConnection;
import java.security.AccessController;
import java.security.PrivilegedAction;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;

/**
 * kafnet (Claude, 2026-11-29): the Java framework's own web traffic, seen and filtered at its URL handlers
 * (KindleHttpURLStreamHandler / KindleHttpsURLStreamHandler), the one place every http/https URL in cvm passes.
 *
 *  - /var/local/kt4-patches/framework/kafnet.block  one URL substring per line (# comments): such requests fail with an
 *                                        IOException before anything is sent. Reloaded when the file changes.
 *  - /var/local/kt4-patches/framework/kafnet.debug  while it exists, every request (caller, method, URL, request headers,
 *                                        first 8 KB of the body, response code) goes to kafnet.log. Contains
 *                                        tokens: delete the log after reading it.
 * Scrubbing of headers happens in Req.headerValue (see SCRUB).
 */
final class ClaudeNet {
    static final String DIR = dir();
    static final File DEBUG = new File(DIR + "kafnet.debug");
    static final File BLOCK = new File(DIR + "kafnet.block");
    static final File LOG = new File(DIR + "kafnet.log");
    static final long LOG_CAP = 2L << 20;
    static final int BODY_CAP = 8192;

    private static long blockStamp = -1;
    private static String[] blockList = new String[0];
    private static int nextId = 1;

    /** Header name (lower case) -> fixed value sent instead. Filled in from what kafnet.log showed. */
    static final String[][] SCRUB = {
        {"x-adp-lto", "0"},
    };

    private ClaudeNet() {}

    private static String dir() {  // -Dkafnet.dir=... only for testing off the device
        try { return System.getProperty("kafnet.dir", "/var/local/kt4-patches/framework/"); } catch (Throwable t) { return "/var/local/kt4-patches/framework/"; }
    }

    static synchronized boolean debug() {
        return Boolean.TRUE.equals(AccessController.doPrivileged(new PrivilegedAction() {
            public Object run() { return Boolean.valueOf(DEBUG.exists()); }
        }));
    }

    static synchronized String blockedBy(final String url) {
        AccessController.doPrivileged(new PrivilegedAction() {
            public Object run() {
                long m = BLOCK.exists() ? BLOCK.lastModified() : 0;
                if (m != blockStamp) {
                    blockStamp = m;
                    List l = new ArrayList();
                    if (m != 0) {
                        try {
                            java.io.BufferedReader r = new java.io.BufferedReader(new java.io.FileReader(BLOCK));
                            try {
                                for (String s; (s = r.readLine()) != null; ) {
                                    s = s.trim();
                                    if (s.length() > 0 && !s.startsWith("#")) l.add(s);
                                }
                            } finally { r.close(); }
                        } catch (IOException e) { /* keep the empty list */ }
                    }
                    blockList = (String[]) l.toArray(new String[l.size()]);
                }
                return null;
            }
        });
        for (int i = 0; i < blockList.length; i++) {
            if (url.indexOf(blockList[i]) >= 0) return blockList[i];
        }
        return null;
    }

    /** Called by the URL handlers for every connection they hand out. */
    static URLConnection wrap(URL url, URLConnection c) throws IOException {
        if (c instanceof ClaudeHttpsConnection || c instanceof ClaudeHttpConnection) return c;
        String u = String.valueOf(url);
        String rule = blockedBy(u);
        if (rule != null) {
            log("blocked [" + rule + "] " + u + "  by " + caller());
            throw new IOException("blocked (kafnet)");
        }
        boolean jdk = c != null && c.getClass().getName().startsWith("sun.net.www.protocol.");
        if (jdk && c instanceof HttpsURLConnection) {
            return new ClaudeHttpsConnection((HttpsURLConnection) c, new Req(url));
        }
        if (jdk && c instanceof HttpURLConnection) {
            return new ClaudeHttpConnection((HttpURLConnection) c, new Req(url));
        }
        if (debug()) log("unwrapped " + (c == null ? "null" : c.getClass().getName()) + " " + u + "  by " + caller());
        return c;
    }

    /** First few stack frames outside the JDK and this hook: which framework service made the request. */
    static String caller() {
        StackTraceElement[] st = new Throwable().getStackTrace();
        StringBuffer b = new StringBuffer();
        int n = 0;
        for (int i = 0; i < st.length && n < 4; i++) {
            String c = st[i].getClassName();
            if (c.startsWith("java.") || c.startsWith("javax.") || c.startsWith("sun.")
                || c.startsWith("com.amazon.kindle.restricted.net.Claude")
                || c.startsWith("com.amazon.kindle.restricted.net.Kindle")) continue;
            if (n++ > 0) b.append(" < ");
            b.append(c.substring(c.lastIndexOf('.') + 1)).append('.').append(st[i].getMethodName());
        }
        return b.length() == 0 ? "?" : b.toString();
    }

    static void log(final String s) {
        long ms = System.currentTimeMillis();
        String frac = String.valueOf(1000 + ms % 1000).substring(1);
        final String line = (ms / 1000) + "." + frac + " [" + Thread.currentThread().getName() + "] " + s + "\n";
        AccessController.doPrivileged(new PrivilegedAction() {
            public Object run() {
                synchronized (ClaudeNet.class) {
                    try {
                        if (LOG.length() > LOG_CAP) {
                            File old = new File(DIR + "kafnet.log.1");
                            old.delete();
                            LOG.renameTo(old);
                        }
                        FileOutputStream o = new FileOutputStream(LOG, true);
                        try { o.write(line.getBytes("UTF-8")); } finally { o.close(); }
                    } catch (Throwable t) { /* logging must never break a request */ }
                }
                return null;
            }
        });
    }

    static String printable(byte[] b, int len) {
        StringBuffer s = new StringBuffer(len);
        for (int i = 0; i < len; i++) {
            int c = b[i] & 0xff;
            if (c == '\n') s.append("\\n");
            else if (c == '\r') s.append("\\r");
            else if (c >= 0x20 && c < 0x7f) s.append((char) c);
            else s.append('.');
        }
        return s.toString();
    }

    /** One request: logs once before it is sent and once when the response arrives. */
    static final class Req {
        final URL url;
        final int id;
        final boolean debug;
        final String caller;
        private boolean sent, answered;
        private ByteArrayOutputStream body;
        private long bodyLen;

        Req(URL url) {
            this.url = url;
            synchronized (ClaudeNet.class) { this.id = nextId++; }
            this.debug = debug();
            this.caller = debug ? caller() : null;
        }

        String headerName(String n) { return n; }

        String headerValue(String n, String v) {
            if (n == null) return v;
            String l = n.toLowerCase();
            for (int i = 0; i < SCRUB.length; i++) {
                if (SCRUB[i][0].equals(l)) {
                    if (debug && v != null && !v.equals(SCRUB[i][1])) log("#" + id + " scrub " + n);
                    return SCRUB[i][1];
                }
            }
            return v;
        }

        synchronized void beforeSend(HttpURLConnection d) {
            if (sent) return;
            sent = true;
            if (!debug) return;
            StringBuffer b = new StringBuffer();
            b.append('#').append(id).append(' ').append(d.getRequestMethod()).append(' ').append(url)
             .append("  by ").append(caller);
            try {
                Map h = d.getRequestProperties();
                for (Iterator it = h.entrySet().iterator(); it.hasNext(); ) {
                    Map.Entry e = (Map.Entry) it.next();
                    b.append("\n    > ").append(e.getKey()).append(": ").append(e.getValue());
                }
            } catch (Throwable t) {
                b.append("\n    > (headers unavailable: ").append(t).append(')');
            }
            log(b.toString());
        }

        OutputStream wrapOut(OutputStream o) {
            if (!debug || o == null) return o;
            synchronized (this) { if (body == null) body = new ByteArrayOutputStream(); }
            return new FilterOutputStream(o) {
                private boolean closed;
                public void write(int c) throws IOException { out.write(c); keep(new byte[]{(byte) c}, 0, 1); }
                public void write(byte[] b, int off, int len) throws IOException { out.write(b, off, len); keep(b, off, len); }
                public void close() throws IOException {
                    try { super.close(); } finally { if (!closed) { closed = true; logBody(); } }
                }
            };
        }

        private synchronized void keep(byte[] b, int off, int len) {
            bodyLen += len;
            int room = BODY_CAP - body.size();
            if (room > 0) body.write(b, off, Math.min(room, len));
        }

        private synchronized void logBody() {
            if (body == null) return;
            byte[] b = body.toByteArray();
            log("#" + id + " body " + bodyLen + " bytes: " + printable(b, b.length) + (bodyLen > b.length ? " ..." : ""));
        }

        synchronized void afterResponse(HttpURLConnection d) {
            if (answered || !debug) return;
            answered = true;
            try {
                StringBuffer b = new StringBuffer();
                b.append('#').append(id).append(" < ").append(d.getResponseCode());
                String[] keep = {"Content-Type", "Content-Length", "Location", "x-amzn-RequestId"};
                for (int i = 0; i < keep.length; i++) {
                    String v = d.getHeaderField(keep[i]);
                    if (v != null) b.append("  ").append(keep[i]).append('=').append(v);
                }
                log(b.toString());
            } catch (Throwable t) {
                log("#" + id + " < failed: " + t);
            }
        }
    }
}
