package com.godot.game;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.os.Build;

import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Godot Android plugin exposing Foreground Service keep-alive controls to GDScript.
 */
public class StarrailBackgroundPlugin extends GodotPlugin {
	private static final int REQ_POST_NOTIFICATIONS = 4103;

	public StarrailBackgroundPlugin(Godot godot) {
		super(godot);
	}

	@Override
	public String getPluginName() {
		return "StarrailBackground";
	}

	@UsedByGodot
	public boolean is_supported() {
		return true;
	}

	@UsedByGodot
	public void set_keep_alive(boolean enabled, String statusText) {
		Activity act = getActivity();
		if (act == null) {
			return;
		}
		if (enabled && Build.VERSION.SDK_INT >= 33) {
			if (ContextCompat.checkSelfPermission(act, Manifest.permission.POST_NOTIFICATIONS)
					!= PackageManager.PERMISSION_GRANTED) {
				ActivityCompat.requestPermissions(
						act,
						new String[]{Manifest.permission.POST_NOTIFICATIONS},
						REQ_POST_NOTIFICATIONS
				);
			}
		}
		BackgroundKeepAliveService.setEnabled(act, enabled, statusText);
	}

	@UsedByGodot
	public void update_status(String statusText) {
		Activity act = getActivity();
		if (act != null) {
			BackgroundKeepAliveService.updateNotification(act, statusText);
		}
	}
}
