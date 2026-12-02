package com.zhuolin.yunkai.service.screen.virtual;

import android.view.Surface;

interface IVirtualScreenShell {
    int createDisplay(in Surface surface, int width, int height, int dpi);
    void releaseDisplay(int displayId);
    int startApp(int displayId, String packageName);
    boolean isInUseOnMainScreen(String packageName);
    String topPackage(int displayId);
    boolean moveToMainDisplay(int displayId, String packageName);
    boolean injectTap(int displayId, int x, int y);
    boolean injectSwipe(int displayId, int x1, int y1, int x2, int y2, int durMs);
    boolean injectKeyEvent(int displayId, int keyCode);
    boolean injectText(int displayId, String text);
    void releaseAll();
    void destroy();
}
