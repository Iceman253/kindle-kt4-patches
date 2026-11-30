package com.amazon.kindle.restricted.net;

import com.amazon.kindle.net.URLStreamHandlerDelegate;
import java.io.IOException;
import java.net.Proxy;
import java.net.URL;
import java.net.URLConnection;
import java.security.AccessControlException;
import sun.net.www.protocol.https.Handler;

/** Replacement URL handler with the same fields and constructor as the firmware one (it is referenced by the framework); every connection goes through ClaudeNet.wrap. */
public class KindleHttpsURLStreamHandler extends Handler {
    private static final String lMU = "https";
    private URLStreamHandlerRegistry lMT;

    public KindleHttpsURLStreamHandler(URLStreamHandlerRegistry uRLStreamHandlerRegistry) {
        this.lMT = uRLStreamHandlerRegistry;
    }

    protected URLConnection openConnection(URL url) throws AccessControlException, IOException {
        URLStreamHandlerDelegate delegate = this.lMT.Uc(lMU);
        if (null != delegate) {
            return ClaudeNet.wrap(url, delegate.openConnection(url));
        }
        return ClaudeNet.wrap(url, super.openConnection(url));
    }

    protected URLConnection openConnection(URL url, Proxy proxy) throws IOException {
        return ClaudeNet.wrap(url, super.openConnection(url, proxy));
    }
}
