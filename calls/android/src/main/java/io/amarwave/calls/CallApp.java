package io.amarwave.calls;

import android.app.Activity;
import android.app.Application;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;

import java.lang.ref.WeakReference;

/**
 * Knows whether the user sees the app. Android creates a provider before everything else
 * of an app, so this needs no line of code in the app. It provides nothing.
 */
public class CallApp extends ContentProvider implements Application.ActivityLifecycleCallbacks {
  /** The newest screen of the app, which is not ours. */
  private static WeakReference<Activity> newest = new WeakReference<>(null);
  private static volatile boolean inFront;

  /** A screen of the app, or null. */
  static Activity activity() {
    return newest.get();
  }

  /** Does the user see the app now? Then it is connected. */
  static boolean inFront() {
    return inFront;
  }

  @Override
  public boolean onCreate() {
    Context app = getContext() == null ? null : getContext().getApplicationContext();
    if (app instanceof Application) ((Application) app).registerActivityLifecycleCallbacks(this);
    return true;
  }

  @Override
  public void onActivityCreated(Activity activity, Bundle state) {
    if (activity instanceof RingActivity) return;
    newest = new WeakReference<>(activity);
    Ringing.created(activity);
  }

  @Override
  public void onActivityResumed(Activity activity) {
    if (activity instanceof RingActivity) return;
    newest = new WeakReference<>(activity);
    inFront = true;
  }

  @Override
  public void onActivityPaused(Activity activity) {
    if (activity == newest.get()) inFront = false;
  }

  @Override
  public void onActivityDestroyed(Activity activity) {
    if (activity == newest.get()) newest.clear();
  }

  @Override public void onActivityStarted(Activity activity) {}
  @Override public void onActivityStopped(Activity activity) {}
  @Override public void onActivitySaveInstanceState(Activity activity, Bundle state) {}

  @Override public Cursor query(Uri uri, String[] a, String b, String[] c, String d) { return null; }
  @Override public String getType(Uri uri) { return null; }
  @Override public Uri insert(Uri uri, ContentValues values) { return null; }
  @Override public int delete(Uri uri, String a, String[] b) { return 0; }
  @Override public int update(Uri uri, ContentValues values, String a, String[] b) { return 0; }
}
