package vc;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Handler;
import android.os.Looper;
import android.view.KeyEvent;
import android.view.Window;
import android.view.WindowManager;

import java.io.FileOutputStream;
import java.io.IOException;

/**
 * Owns one MediaSession for Voice Companion while read-aloud is running.
 *
 * <p>Android sends Bluetooth AVRCP play/pause keys to the app that owns the
 * active media session, never through the input queue, so a Lua-only plugin
 * cannot see them.  This class is loaded from {@code classes.dex} at runtime
 * by the plugin; each press is appended as one word ("toggle", "play" or
 * "pause") to a small file the Lua side polls.
 *
 * <p>Only public framework APIs are used so the class keeps working under the
 * hidden-API restrictions.  The class is intentionally small and has no
 * dependency on the app: it only needs a {@link Context}.
 */
public final class MediaBridge {
    private static MediaSession session;
    private static String eventPath;

    private MediaBridge() {
    }

    /** Start owning the media session, writing presses to {@code path}. */
    public static synchronized void start(Context context, String path) {
        eventPath = path;
        if (session != null) {
            return;
        }

        MediaSession s = new MediaSession(context, "VoiceCompanion");
        // Deprecated on newer APIs, but older ones need these flags to take
        // media buttons and transport controls.
        s.setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS
                | MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS);
        // The session is created on KOReader's native thread, which has no
        // Looper; deliver the callback on the Java main thread instead.
        s.setCallback(new MediaSession.Callback() {
            @Override
            public boolean onMediaButtonEvent(Intent intent) {
                KeyEvent event = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT);
                if (event == null || event.getAction() != KeyEvent.ACTION_DOWN) {
                    return false;
                }
                switch (event.getKeyCode()) {
                    case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
                    case KeyEvent.KEYCODE_HEADSETHOOK:
                        write("toggle");
                        return true;
                    case KeyEvent.KEYCODE_MEDIA_PLAY:
                        write("play");
                        return true;
                    case KeyEvent.KEYCODE_MEDIA_PAUSE:
                        write("pause");
                        return true;
                    default:
                        return false;
                }
            }
        }, new Handler(Looper.getMainLooper()));

        setState(s, false);
        s.setActive(true);
        session = s;
    }

    /** Tell the system (and the earbuds) whether read-aloud is playing. */
    public static synchronized void setPlaying(boolean playing) {
        if (session == null) {
            return;
        }
        setState(session, playing);
    }

    /**
     * Keep the activity's screen on (or let it sleep again).
     *
     * <p>Changing window flags from the Lua/JNI thread throws
     * {@code CalledFromWrongThreadException}, because the layout update ends
     * in {@code ViewRootImpl.requestLayout()}.  Posting the change through the
     * activity's main looper avoids that.
     */
    public static void setKeepScreenOn(final Activity activity, final boolean keepOn) {
        if (activity == null) {
            return;
        }
        activity.runOnUiThread(new Runnable() {
            @Override
            public void run() {
                Window window = activity.getWindow();
                if (window == null) {
                    return;
                }
                if (keepOn) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                }
            }
        });
    }

    /** Release the session; safe to call more than once. */
    public static synchronized void stop() {
        if (session == null) {
            return;
        }
        session.setActive(false);
        session.release();
        session = null;
    }

    private static void setState(MediaSession s, boolean playing) {
        s.setPlaybackState(new PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY
                        | PlaybackState.ACTION_PAUSE
                        | PlaybackState.ACTION_PLAY_PAUSE)
                .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                        PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1.0f)
                .build());
    }

    private static void write(String word) {
        String path = eventPath;
        if (path == null) {
            return;
        }
        try {
            FileOutputStream out = new FileOutputStream(path, true);
            try {
                out.write((word + "\n").getBytes("UTF-8"));
            } finally {
                out.close();
            }
        } catch (IOException ignored) {
            // Read-aloud keeps working; this one press is simply lost.
        }
    }
}
