package com.amazon.kindle.device;

import com.amazon.ebook.util.log.Log;
import com.amazon.kindle.util.lipc.LipcService;
import com.amazon.kindle.util.lipc.LipcSource;
import com.amazon.kindle.util.lipc.LipcTarget;

/** kafnet (Claude, 2026-11-30): metrics are dropped here - nothing is assembled or sent to minervad. */
public class MinervaMetricsImpl implements MinervaMetrics {
    public static final Log LOG = Log.wa("MinervaMetricsImpl");
    public static final LipcSource lipcSource = LipcService.getInstance().getDefaultSource();
    public static final String imm = "com.lab126.minervad";
    public static final LipcTarget imn = lipcSource.getTarget(imm);
    public static int imo = 0;
    public static int imp = 1;
    public static int imq = 2;
    public static String imr = "schemaId";
    public static String ims = "mgId";
    public static String imt = "emitMinervaMetrics";
    private static MinervaMetrics imu = null;

    private MinervaMetricsImpl() {
    }

    public static synchronized MinervaMetrics bUt() {
        if (imu == null) {
            imu = new MinervaMetricsImpl();
        }
        return imu;
    }

    @Override // com.amazon.kindle.device.MinervaMetrics
    public final synchronized int a(String str, String str2, MinervaPayload minervaPayload) {
        return imo;  // kafnet: dropped
    }
}
