package com.godot.game;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;
import android.util.Log;

import androidx.core.app.NotificationCompat;

import org.godotengine.godot.Godot;
import org.godotengine.godot.GodotLib;

import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Android Foreground Service that keeps the process alive with a partial WakeLock
 * and pumps GodotLib.step() on the Godot render thread while the Activity is in the background,
 * enabling continuous game simulation and AI Agent / Arena HTTP requests in the background.
 */
public class BackgroundKeepAliveService extends Service {
	private static final String TAG = "StarrailBgService";
	private static final String CHANNEL_ID = "starrail_bg_channel";
	private static final int NOTIFICATION_ID = 4102;
	private static final String EXTRA_STATUS = "status_text";

	private static final AtomicBoolean sEnabled = new AtomicBoolean(false);
	private static final AtomicBoolean sInBackground = new AtomicBoolean(false);
	private static volatile BackgroundKeepAliveService sInstance = null;

	private PowerManager.WakeLock wakeLock;
	private ScheduledExecutorService scheduler;
	private ScheduledFuture<?> stepTask;
	private final AtomicBoolean stepQueued = new AtomicBoolean(false);

	public static void setEnabled(Context context, boolean enabled, String statusText) {
		sEnabled.set(enabled);
		if (context == null) {
			return;
		}
		Context appCtx = context.getApplicationContext();
		if (enabled) {
			Intent intent = new Intent(appCtx, BackgroundKeepAliveService.class);
			intent.putExtra(EXTRA_STATUS, statusText != null && !statusText.isEmpty() ? statusText : "舰队与 AI 托管正在后台持续推进");
			try {
				if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
					appCtx.startForegroundService(intent);
				} else {
					appCtx.startService(intent);
				}
			} catch (Exception e) {
				Log.w(TAG, "Unable to start foreground service: " + e.getMessage());
			}
		} else {
			try {
				appCtx.stopService(new Intent(appCtx, BackgroundKeepAliveService.class));
			} catch (Exception e) {
				Log.w(TAG, "Unable to stop foreground service: " + e.getMessage());
			}
		}
	}

	public static void setInBackground(boolean inBackground) {
		sInBackground.set(inBackground);
		BackgroundKeepAliveService inst = sInstance;
		if (inst != null) {
			inst.updateStepPump();
		}
	}

	public static void updateNotification(Context context, String statusText) {
		if (!sEnabled.get() || context == null || statusText == null || statusText.isEmpty()) {
			return;
		}
		BackgroundKeepAliveService inst = sInstance;
		if (inst != null) {
			NotificationManager nm = (NotificationManager) inst.getSystemService(Context.NOTIFICATION_SERVICE);
			if (nm != null) {
				nm.notify(NOTIFICATION_ID, inst.buildNotification(statusText));
			}
		}
	}

	@Override
	public void onCreate() {
		super.onCreate();
		sInstance = this;
		createChannel();
		PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
		if (pm != null) {
			wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "StarrailLegacy:BackgroundKeepAlive");
			wakeLock.setReferenceCounted(false);
		}
		scheduler = Executors.newSingleThreadScheduledExecutor();
	}

	@Override
	public int onStartCommand(Intent intent, int flags, int startId) {
		String status = intent != null ? intent.getStringExtra(EXTRA_STATUS) : null;
		if (status == null || status.isEmpty()) {
			status = "舰队与 AI 托管正在后台持续推进";
		}
		Notification notification = buildNotification(status);
		try {
			if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
				startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
			} else {
				startForeground(NOTIFICATION_ID, notification);
			}
		} catch (Exception e) {
			Log.w(TAG, "startForeground failed: " + e.getMessage());
		}
		if (wakeLock != null && !wakeLock.isHeld()) {
			try {
				wakeLock.acquire(12L * 60L * 60L * 1000L);
			} catch (Exception e) {
				Log.w(TAG, "WakeLock acquire failed: " + e.getMessage());
			}
		}
		updateStepPump();
		return START_STICKY;
	}

	private synchronized void updateStepPump() {
		boolean shouldPump = sEnabled.get() && sInBackground.get();
		if (shouldPump && stepTask == null && scheduler != null && !scheduler.isShutdown()) {
			stepTask = scheduler.scheduleWithFixedDelay(() -> {
				if (!sEnabled.get() || !sInBackground.get()) {
					return;
				}
				Godot godot = GodotApp.getActiveGodot();
				if (godot == null) {
					return;
				}
				if (stepQueued.compareAndSet(false, true)) {
					godot.runOnRenderThread(() -> {
						try {
							if (sEnabled.get() && sInBackground.get()) {
								GodotLib.step();
							}
						} catch (Throwable t) {
							Log.w(TAG, "Background step error: " + t.getMessage());
						} finally {
							stepQueued.set(false);
						}
					});
				}
			}, 120, 100, TimeUnit.MILLISECONDS);
		} else if (!shouldPump && stepTask != null) {
			stepTask.cancel(false);
			stepTask = null;
			stepQueued.set(false);
		}
	}

	@Override
	public void onDestroy() {
		sInstance = null;
		if (stepTask != null) {
			stepTask.cancel(false);
			stepTask = null;
		}
		if (scheduler != null) {
			scheduler.shutdownNow();
			scheduler = null;
		}
		if (wakeLock != null && wakeLock.isHeld()) {
			try {
				wakeLock.release();
			} catch (Exception ignored) {
			}
		}
		super.onDestroy();
	}

	@Override
	public IBinder onBind(Intent intent) {
		return null;
	}

	private void createChannel() {
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
			NotificationChannel channel = new NotificationChannel(
					CHANNEL_ID,
					"星轨遗产后台挂机",
					NotificationManager.IMPORTANCE_LOW
			);
			channel.setDescription("保持舰队模拟与 AI 托管在后台持续运行");
			channel.setShowBadge(false);
			NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
			if (nm != null) {
				nm.createNotificationChannel(channel);
			}
		}
	}

	private Notification buildNotification(String statusText) {
		Intent launch = new Intent(this, GodotApp.class);
		launch.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
		int piFlags = PendingIntent.FLAG_UPDATE_CURRENT;
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
			piFlags |= PendingIntent.FLAG_IMMUTABLE;
		}
		PendingIntent pendingIntent = PendingIntent.getActivity(this, 0, launch, piFlags);
		int iconRes = getApplicationInfo().icon;
		return new NotificationCompat.Builder(this, CHANNEL_ID)
				.setContentTitle("星轨遗产 · 后台运行中")
				.setContentText(statusText)
				.setSmallIcon(iconRes)
				.setOngoing(true)
				.setOnlyAlertOnce(true)
				.setPriority(NotificationCompat.PRIORITY_LOW)
				.setContentIntent(pendingIntent)
				.build();
	}
}
