// Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
// SPDX-License-Identifier: MIT
(function () {
	"use strict";

	var SECRET_SCHEME = "rsa-oaep-sha256";
	var OAEP_SHA256_OVERHEAD = 66; // 2 * hLen(32) + 2
	var ENCRYPTION_ERROR = "Encryption unavailable — reload MacSide on the Mac.";
	var TOKEN_KEY = "macside.token";
	var GROUP_KEY = "macside.group";
	var DEVICE_KEY = "macside.deviceSecret";
	var DEVICE_NAME_KEY = "macside.deviceName";
	var THEME_KEY = "macside.theme";
	var SHOW_ALL_KEY = "macside.showAll";
	var VIEW_KEY = "macside.view";
	var DENSITY_KEY = "macside.density";
	var DEFAULT_VIEW = {
		minimal: false,
		quick: true,
		status: true,
		descriptions: true,
		hiddenGroups: []
	};
	var CHIPS_KEY = "macside.chips";
	// Premade status-strip chips. The first three ship enabled; the
	// rest are opt-in. All are fed by the existing /status poll plus
	// /now-playing, so enabling one costs no extra polling.
	var DEFAULT_CHIPS = ["reach", "vol", "battery"];
	var CHIP_CATALOG = [
		{ id: "reach", label: "Mac state", detail: "Locked / Unlocked / Offline" },
		{ id: "vol", label: "Volume", detail: "Volume % or Muted" },
		{ id: "battery", label: "Battery", detail: "Charge % and charging" },
		{ id: "now", label: "Now playing", detail: "Current track" },
		{ id: "output", label: "Audio output", detail: "Current output device" },
		{ id: "access", label: "My access", detail: "Master / Trusted / Spectate" },
		{ id: "terminal", label: "Terminal", detail: "Run in Terminal on/off" },
		{ id: "transfer", label: "File from Mac", detail: "Waiting file name" },
		{ id: "sys", label: "System", detail: "CPU, RAM and temperatures" }
	];
	var CHIP_DOM = {
		reach: "chipReach",
		vol: "chipVol",
		battery: "chipBattery",
		now: "chipNow",
		output: "chipOutput",
		access: "chipAccess",
		terminal: "chipTerminal",
		transfer: "chipTransfer",
		sys: "chipSys"
	};
	// Metrics for the combined System chip, in fixed display order.
	// All on by default; the owner narrows the subset per phone.
	var DEFAULT_SYS_METRICS = ["cpu", "ram", "cpuTemp", "gpuTemp"];
	var SYS_METRIC_CATALOG = [
		{ id: "cpu", label: "CPU %" },
		{ id: "ram", label: "RAM %" },
		{ id: "cpuTemp", label: "CPU temp" },
		{ id: "gpuTemp", label: "GPU temp" }
	];
	var THEMES = [
		"standard",
		"oled",
		"contrast",
		"ocean",
		"sunset",
		"forest",
		"violet",
		"dracula",
		"nord",
		"solarized",
		"gruvbox",
		"catppuccin",
		"tokyonight",
		"light"
	];
	var THEME_META = {
		standard: "#090d12",
		oled: "#000000",
		contrast: "#000000",
		ocean: "#07111c",
		sunset: "#1a0d13",
		forest: "#08150f",
		violet: "#0e0a1f",
		dracula: "#23242f",
		nord: "#2e3440",
		solarized: "#002b36",
		gruvbox: "#282828",
		catppuccin: "#1e1e2e",
		tokyonight: "#1a1b26",
		light: "#f2f4f7"
	};
	var THEME_LABELS = {
		standard: "Standard",
		oled: "OLED",
		contrast: "Contrast",
		ocean: "Ocean",
		sunset: "Sunset",
		forest: "Forest",
		violet: "Violet",
		dracula: "Dracula",
		nord: "Nord",
		solarized: "Solarized",
		gruvbox: "Gruvbox",
		catppuccin: "Catppuccin",
		tokyonight: "Tokyo Night",
		light: "Light (for weirdos)"
	};
	// Small previews of each theme's real palette, used by the picker.
	var THEME_SWATCH = {
		standard: { bg: "#090d12", accent: "#6ee7b7", soft: "#223042" },
		oled: { bg: "#000000", accent: "#66ffc2", soft: "#343436" },
		contrast: { bg: "#000000", accent: "#ffff4d", soft: "#ffffff" },
		ocean: { bg: "#07111c", accent: "#55c9ff", soft: "#1d3a55" },
		sunset: { bg: "#1a0d13", accent: "#ffa46b", soft: "#543040" },
		forest: { bg: "#08150f", accent: "#8ee58f", soft: "#244631" },
		violet: { bg: "#0e0a1f", accent: "#a78bfa", soft: "#322a5e" },
		dracula: { bg: "#23242f", accent: "#ff79c6", soft: "#44475a" },
		nord: { bg: "#2e3440", accent: "#88c0d0", soft: "#434c5e" },
		solarized: { bg: "#002b36", accent: "#6bb0e0", soft: "#0e4a5a" },
		gruvbox: { bg: "#282828", accent: "#fabd2f", soft: "#504945" },
		catppuccin: { bg: "#1e1e2e", accent: "#cba6f7", soft: "#45475a" },
		tokyonight: { bg: "#1a1b26", accent: "#7aa2f7", soft: "#363a52" },
		light: { bg: "#f2f4f7", accent: "#0a7d5a", soft: "#d3dbe6" }
	};
	var PALETTE = [
		"#6ee7b7",
		"#7dd3fc",
		"#fcd34d",
		"#c4b5fd",
		"#fca5a5",
		"#f9a8d4"
	];
	// These buttons need the master token and can never go into a scene.
	var CUSTOM_SCENE_DENY = [
		"unlock",
		"shutdown",
		"restart",
		"sleep",
		"empty_trash",
		"screenshot",
		"clipboard_get",
		"reload_scripts"
	];
	var HOME_PAGE = {
		id: "@home",
		label: "Home",
		icon: "🏠"
	};
	var MENU_PAGES = [
		{ id: "@scenes", label: "Set Mode", icon: "\u2728" },
		{ id: "@sound", label: "Sound", icon: "🔊" },
		{ id: "@find", label: "Find", icon: "🔔" },
		{ id: "@system", label: "System", icon: "🖥️" },
		{ id: "@clipboard", label: "Clips", icon: "📋" },
		{ id: "@stats", label: "Stats", icon: "📊" },
		{ id: "@backup", label: "Backup", icon: "💾" },
		{ id: "@history", label: "History", icon: "🕒" }
	];
	var MORE_PAGE = {
		id: "@more",
		label: "More",
		icon: "⋄"
	};
	var RECEIVE_PAGE = {
		id: "@receive",
		label: "Receive from Mac",
		icon: "⬇"
	};
	var SPECIAL_PAGES = [HOME_PAGE, MORE_PAGE, RECEIVE_PAGE].concat(
		MENU_PAGES
	);
	var MENU_ACTIONS = [
		"reload_scripts",
		"settings",
		"notify_mac",
		"force_note",
		"audio_output_next",
		"audio_output_current",
		"audio_output_list",
		"audio_output_select",
		"clipboard_get",
		"clipboard_set",
		"battery_status",
		"lan_ip",
		"empty_trash",
		"eject_disks",
		"privacy_mode",
		"restart",
		"shutdown"
	];
	// Dangerous actions live in their own Admin group at the bottom of
	// Home, away from the everyday groups. They still go through the
	// server-driven confirm dialog in runAction.
	var DANGER_ACTIONS = ["restart", "shutdown", "empty_trash"];
	var DEFAULT_PINNED = [
		"lock",
		"wifi_toggle",
		"sleep"
	];
	var QUICK_LABELS = {
		lock: "Lock",
		wifi_toggle: "Wi-Fi",
		sleep: "Sleep",
		volume_mute: "Mute",
		play_pause: "Play",
		next_track: "Track ▶",
		previous_track: "◀ Track",
		clipboard_get: "Read clip",
		audio_output_next: "Audio",
		space_prev: "◀ Space",
		space_next: "Space ▶"
	};

	var state = {
		token: "",
		actions: [],
		groups: [],
		group: "",
		subgroup: "",
		lastGroup: "",
		scenes: [],
		installedApps: [],
		scripts: [],
		outputs: [],
		currentOutput: "",
		nowPlaying: null,
		systemInfo: null,
		clips: [],
		status: null,
		systemTimer: null,
		role: "",
		deviceStatus: "",
		crypto: null,
		terminal: false,
		layout: {
			order: [],
			hidden: [],
			pinned: DEFAULT_PINNED.slice()
		},
		pairPoll: null,
		statusPoll: null,
		filter: "",
		theme: "standard",
		showAll: false,
		view: {
			minimal: false,
			quick: true,
			status: true,
			descriptions: true,
			hiddenGroups: []
		},
		chips: DEFAULT_CHIPS.slice(),
		sysMetrics: DEFAULT_SYS_METRICS.slice(),
		density: "comfortable",
		brightnessLevel: 50,
		brightnessSteps: null,
		shotUrl: "",
		statusBusy: false,
		busy: false,
		receiveBusy: false,
		outputPickerResolve: null,
		pendingConnect: false,
		lastPingId: 0,
		audioContext: null,
		alertsPrimed: false
	};

	try {
		state.lastPingId =
			parseInt(localStorage.getItem("macsideLastPing"), 10) || 0;
	} catch (err) {}

	function $(selector) {
		return document.querySelector(selector);
	}

	function clear(node) {
		while (node.firstChild) {
			node.removeChild(node.firstChild);
		}
	}

	// The Mac app can set a starting color for phones that have never picked
	// one. It is served in panel.html so it is available before any API call.
	function defaultTheme() {
		try {
			var meta = document.querySelector(
				'meta[name="macside-default-theme"]'
			);
			var name = meta && meta.getAttribute("content");
			return THEMES.indexOf(name) >= 0 ? name : "standard";
		} catch (err) {
			return "standard";
		}
	}

	function currentTheme() {
		try {
			var saved = localStorage.getItem(THEME_KEY);
			if (THEMES.indexOf(saved) >= 0) {
				return saved;
			}
		} catch (err) {}
		return defaultTheme();
	}

	function applyTheme(name, persist) {
		var theme =
			THEMES.indexOf(name) >= 0 ? name : defaultTheme();
		state.theme = theme;
		document.documentElement.setAttribute(
			"data-theme",
			theme
		);
		var meta = document.querySelector(
			'meta[name="theme-color"]'
		);
		if (meta) {
			meta.setAttribute("content", THEME_META[theme]);
		}
		var label = THEME_LABELS[theme];
		els.themeBtn.title =
			"Theme: " + label + " (tap to pick a color)";
		els.themeBtn.setAttribute(
			"aria-label",
			els.themeBtn.title
		);
		if (persist !== false) {
			try {
				localStorage.setItem(THEME_KEY, theme);
			} catch (err) {}
		}
	}

	function closeThemePicker() {
		els.themeModal.hidden = true;
	}

	function openThemePicker() {
		renderThemeList();
		els.themeModal.hidden = false;
	}

	function renderThemeList() {
		clear(els.themeList);
		THEMES.forEach(function (name) {
			var swatch = THEME_SWATCH[name] || THEME_SWATCH.standard;
			var selected = name === state.theme;
			var choice = document.createElement("button");
			choice.type = "button";
			choice.className =
				"theme-choice" + (selected ? " selected" : "");
			choice.setAttribute(
				"aria-pressed",
				selected ? "true" : "false"
			);
			var preview = document.createElement("span");
			preview.className = "theme-preview";
			preview.style.backgroundColor = swatch.bg;
			var accentBar = document.createElement("span");
			accentBar.className = "theme-bar wide";
			accentBar.style.backgroundColor = swatch.accent;
			var softBar = document.createElement("span");
			softBar.className = "theme-bar short";
			softBar.style.backgroundColor = swatch.soft;
			preview.appendChild(accentBar);
			preview.appendChild(softBar);
			var info = document.createElement("span");
			info.className = "theme-choice-info";
			var label = document.createElement("span");
			label.className = "theme-choice-name";
			label.textContent = THEME_LABELS[name] || name;
			var sub = document.createElement("span");
			sub.className = "theme-choice-state";
			sub.textContent = selected ? "Using now \u2713" : "Tap to use";
			info.appendChild(label);
			info.appendChild(sub);
			choice.appendChild(preview);
			choice.appendChild(info);
			choice.addEventListener("click", function () {
				chooseTheme(name);
			});
			els.themeList.appendChild(choice);
		});
	}

	function chooseTheme(name) {
		applyTheme(name);
		renderThemeList();
		closeThemePicker();
		setStatus("ok", "Theme: " + (THEME_LABELS[name] || name));
	}

	function applyDensity() {
		if (state.density === "compact") {
			document.documentElement.setAttribute(
				"data-density",
				"compact"
			);
		} else {
			document.documentElement.removeAttribute("data-density");
		}
	}

	function toggleDensity() {
		state.density =
			state.density === "compact" ? "comfortable" : "compact";
		try {
			localStorage.setItem(DENSITY_KEY, state.density);
		} catch (err) {}
		applyDensity();
		renderView();
	}

	function isMenuAction(name) {
		return MENU_ACTIONS.indexOf(name) >= 0;
	}

	function isDangerAction(name) {
		return DANGER_ACTIONS.indexOf(name) >= 0;
	}

	// The two brightness step actions are replaced in the grid by one
	// Brightness tile (presets + slider sheet); they stay runnable from
	// Arrange/search-excluded layouts only via that sheet.
	function isBrightnessStep(name) {
		return name === "brightness_up" || name === "brightness_down";
	}

	// volume_set is replaced in the grid/search by one plain Volume
	// tile opening the dedicated Volume sheet (like the brightness
	// steps); the generic range-dialog path stays for other entries.
	function isVolumeSet(name) {
		return name === "volume_set";
	}

	function toggleShowAll() {
		state.showAll = !state.showAll;
		try {
			localStorage.setItem(
				SHOW_ALL_KEY,
				state.showAll ? "1" : "0"
			);
		} catch (err) {}
		renderNav();
		renderGrid();
		renderMenu();
	}

	function isFullscreen() {
		return !!(
			document.fullscreenElement ||
			document.webkitFullscreenElement
		);
	}

	function renderFullscreenButton() {
		var root = document.documentElement;
		els.topFullscreen.hidden = !(
			root.requestFullscreen || root.webkitRequestFullscreen
		);
		els.topFullscreen.textContent = isFullscreen()
			? "\u2922"
			: "\u26f6";
		els.topFullscreen.title = isFullscreen()
			? "Exit fullscreen"
			: "Fullscreen";
		els.topFullscreen.setAttribute(
			"aria-label",
			els.topFullscreen.title
		);
		els.topFullscreen.setAttribute(
			"aria-pressed",
			isFullscreen() ? "true" : "false"
		);
	}

	// Spectate devices are authenticated by the server as read-only: the
	// panel renders view-only (dimmed buttons, guard message on tap) and
	// the server rejects every mutation regardless of this UI.
	var SPECTATE_MESSAGE =
		"Spectate mode: this device can view MacSide but cannot run or change anything.";

	function isSpectate() {
		return (
			state.role === "spectate" ||
			state.deviceStatus === "spectate"
		);
	}

	function blockedBySpectate() {
		if (!isSpectate()) {
			return false;
		}
		setStatus("err", SPECTATE_MESSAGE);
		return true;
	}

	function applySpectateUi() {
		if (document.body) {
			document.body.classList.toggle("spectate", isSpectate());
		}
	}

	function renderTerminalButton() {
		els.topTerminal.hidden =
			!state.terminal || state.role !== "admin";
		els.topTerminal.title = "Run in Terminal";
		els.topTerminal.setAttribute("aria-label", "Run in Terminal");
	}

	// Fullscreen extras: search, menu and exit become bottom icon
	// buttons (the top bar and bottom navbar are hidden). Only shown
	// while actually fullscreen; search only on action surfaces.
	function syncFsBar() {
		var fs = isFullscreen();
		// JS mirror of :fullscreen, so WebKit needs no pseudo-class luck.
		document.documentElement.classList.toggle("fs-on", fs);
		if (!fs) {
			document.body.classList.remove("fs-search-open");
			// The fs menu button is gone outside fullscreen; close it.
			setTopMenuOpen(false);
		}
		var onActionSurface =
			state.group === "@home" || !isSpecialPage(state.group);
		if (!onActionSurface || state.view.minimal) {
			// The strip cannot show here (filterbar is hidden), so do
			// not leave fs-search-open stale behind a hidden button.
			document.body.classList.remove("fs-search-open");
		}
		els.fsSearchBtn.hidden = !(
			fs &&
			onActionSurface &&
			!state.view.minimal
		);
		els.fsMenuBtn.hidden = !fs;
		els.fsExitBtn.hidden = !fs;
		els.fsBar.hidden =
			els.fsSearchBtn.hidden &&
			els.fsMenuBtn.hidden &&
			els.fsExitBtn.hidden;
		els.fsSearchBtn.setAttribute(
			"aria-expanded",
			document.body.classList.contains("fs-search-open")
				? "true"
				: "false"
		);
	}

	function setFsSearchOpen(open) {
		if (open) {
			setTopMenuOpen(false);
		}
		document.body.classList.toggle("fs-search-open", !!open);
		els.fsSearchBtn.setAttribute(
			"aria-expanded",
			open ? "true" : "false"
		);
		if (open) {
			els.filterInput.focus();
		}
	}

	function toggleFullscreen() {
		try {
			if (isFullscreen()) {
				var exit =
					document.exitFullscreen ||
					document.webkitExitFullscreen;
				if (exit) {
					var exitResult = exit.call(document);
					if (exitResult && exitResult.catch) {
						exitResult.catch(function () {});
					}
				}
			} else {
				var root = document.documentElement;
				var enter =
					root.requestFullscreen ||
					root.webkitRequestFullscreen;
				if (enter) {
					var enterResult = enter.call(root);
					if (enterResult && enterResult.catch) {
						enterResult.catch(function () {});
					}
				}
			}
		} catch (err) {}
	}

	function renderMenu() {
		clear(els.menuActions);
		state.actions
			.filter(function (action) {
				return (
					isMenuAction(action.name) &&
					!isDangerAction(action.name) &&
					!isHidden(action.name)
				);
			})
			.forEach(function (action) {
				var button = pageButton(
					action.icon + " " + action.label,
					"ghost",
					function () {
						closeMenu();
						runAction(action, button);
					}
				);
				button.title = action.note || action.label;
				els.menuActions.appendChild(button);
			});

		els.menuDevices.hidden = state.role !== "admin";
		els.menuTerminal.textContent = state.terminal
			? ">_\u00a0 Enabled \u2014 tap to disable"
			: ">_\u00a0 Enable Run in Terminal";
		els.menuShowAll.textContent = state.showAll
			? "Hide extra buttons"
			: "Show all buttons";
		els.menuShowAll.setAttribute(
			"aria-pressed",
			state.showAll ? "true" : "false"
		);
	}

	function openOutputPicker() {
		return new Promise(function (resolve) {
			state.outputPickerResolve = resolve;
			clear(els.outputPickerList);
			els.outputPickerModal.hidden = false;
			els.outputPickerList.appendChild(
				makeNode("div", "page-card", "Loading audio outputs...")
			);
			api("/audio-outputs")
				.then(function (data) {
					clear(els.outputPickerList);
					var outputs = Array.isArray(data.outputs)
						? data.outputs
						: [];
					if (!outputs.length) {
						els.outputPickerList.appendChild(
							makeNode(
								"div",
								"page-card",
								"No audio outputs were found. Install switchaudio-osx on the Mac, then reload this page."
							)
						);
						return;
					}
					var current = data.current || "";
					outputs.forEach(function (name) {
						var row = makeNode(
							"button",
							"output-row" +
								(name === current ? " current" : ""),
							""
						);
						row.type = "button";
						row.appendChild(
							makeNode(
								"span",
								"output-icon",
								name === current ? "\u2713" : "\u{1f50a}"
							)
						);
						row.appendChild(
							makeNode("span", "output-name", name)
						);
						row.appendChild(
							makeNode(
								"span",
								"output-meta",
								name === current ? "Current" : "Switch"
							)
						);
						row.addEventListener("click", function () {
							closeOutputPicker(name);
						});
						els.outputPickerList.appendChild(row);
					});
				})
				.catch(function (err) {
					clear(els.outputPickerList);
					els.outputPickerList.appendChild(
						makeNode(
							"div",
							"page-card",
							"Could not read audio outputs: " +
								(err.message || "unknown error")
						)
					);
				});
		});
	}

	function closeOutputPicker(value) {
		els.outputPickerModal.hidden = true;
		var resolve = state.outputPickerResolve;
		state.outputPickerResolve = null;
		if (resolve) {
			resolve(value === undefined ? null : value);
		}
	}

	// Brightness sheet: presets + slider backed by the server's direct
	// read/set API (DisplayServices SPI). The slider seeds from the
	// Mac's real brightness, applies live (debounced), and polls while
	// open so Mac keyboard changes show up. Only when the API is
	// unavailable does it fall back to the legacy key-step method
	// (brightness_up/down actions), seeded from the last readback.
	var brightnessBusy = false;
	var brightnessApiAvailable = null;
	var brightnessPollTimer = null;
	var brightnessSliderActive = false;
	var brightnessSendTimer = null;
	var brightnessPending = null;
	var brightnessInFlight = false;
	var brightnessLastSent = null;
	var brightnessExternalDrift = false;

	function clampPercent(value) {
		var percent = parseInt(value, 10) || 0;
		return Math.max(0, Math.min(100, percent));
	}

	async function fetchBrightness() {
		try {
			var data = await api("/brightness");
			if (data && typeof data.brightness === "number") {
				brightnessApiAvailable = true;
				return clampPercent(Math.round(data.brightness));
			}
			brightnessApiAvailable = false;
			return null;
		} catch (err) {
			brightnessApiAvailable = false;
			return null;
		}
	}

	function applyBrightnessReadback(percent) {
		state.brightnessLevel = percent;
		state.brightnessSteps = Math.round((percent / 100) * 16);
		if (!brightnessSliderActive && brightnessPending === null) {
			els.brightnessRange.value = String(percent);
			els.brightnessValue.textContent = percent + "%";
		}
	}

	function stopBrightnessPoll() {
		if (brightnessPollTimer) {
			clearInterval(brightnessPollTimer);
			brightnessPollTimer = null;
		}
	}

	function startBrightnessPoll() {
		stopBrightnessPoll();
		brightnessPollTimer = setInterval(function () {
			if (els.brightnessModal.hidden) {
				stopBrightnessPoll();
				return;
			}
			fetchBrightness().then(function (percent) {
				if (percent === null || els.brightnessModal.hidden) {
					return;
				}
				if (brightnessSliderActive) {
					// Do not fight the thumb, but remember the
					// Mac moved externally so the release send
					// still lands the slider's value.
					if (
						percent !==
						clampPercent(els.brightnessRange.value)
					) {
						brightnessExternalDrift = true;
					}
					return;
				}
				applyBrightnessReadback(percent);
				brightnessLastSent = percent;
				brightnessExternalDrift = false;
			});
		}, 2000);
	}

	function openBrightness() {
		els.brightnessRange.value = String(state.brightnessLevel);
		els.brightnessValue.textContent = state.brightnessLevel + "%";
		els.brightnessModal.hidden = false;
		brightnessLastSent = null;
		fetchBrightness().then(function (percent) {
			if (percent !== null && !els.brightnessModal.hidden) {
				applyBrightnessReadback(percent);
				brightnessLastSent = percent;
			}
		});
		startBrightnessPoll();
	}

	function closeBrightness() {
		stopBrightnessPoll();
		brightnessSliderActive = false;
		els.brightnessModal.hidden = true;
		flushBrightness();
	}

	async function directSetBrightness(percent) {
		try {
			var data = await api("/brightness", {
				method: "POST",
				body: JSON.stringify({ percent: percent })
			});
			if (data && data.ok) {
				brightnessApiAvailable = true;
				state.brightnessLevel =
					typeof data.brightness === "number"
						? clampPercent(Math.round(data.brightness))
						: percent;
				state.brightnessSteps = Math.round(
					(state.brightnessLevel / 100) * 16
				);
				return true;
			}
			brightnessApiAvailable = false;
			return false;
		} catch (err) {
			brightnessApiAvailable = false;
			return false;
		}
	}

	function pumpBrightness() {
		if (brightnessInFlight || brightnessPending === null) {
			return;
		}
		if (isSpectate()) {
			brightnessPending = null;
			return;
		}
		var percent = brightnessPending;
		brightnessPending = null;
		if (
			percent === brightnessLastSent &&
			!brightnessExternalDrift
		) {
			return;
		}
		brightnessExternalDrift = false;
		if (brightnessSendTimer) {
			clearTimeout(brightnessSendTimer);
			brightnessSendTimer = null;
		}
		brightnessInFlight = true;
		brightnessLastSent = percent;
		if (brightnessApiAvailable === false) {
			// Known-unavailable API: skip the direct attempt and
			// go straight to the key-step fallback.
			fallbackSetBrightness(percent).then(function () {
				brightnessInFlight = false;
				pumpBrightness();
			});
			return;
		}
		directSetBrightness(percent).then(function (ok) {
			brightnessInFlight = false;
			if (!ok) {
				brightnessLastSent = null;
				// Direct set failed once for this request: fall
				// back to the key-step delta for it, seeded from
				// the last tracked level, then pump any newer
				// pending value.
				fallbackSetBrightness(percent).then(pumpBrightness);
				return;
			}
			pumpBrightness();
		});
	}

	function queueBrightness(percent) {
		brightnessPending = percent;
		if (brightnessSendTimer) {
			clearTimeout(brightnessSendTimer);
		}
		brightnessSendTimer = setTimeout(pumpBrightness, 200);
	}

	function flushBrightness() {
		if (brightnessSendTimer) {
			clearTimeout(brightnessSendTimer);
			brightnessSendTimer = null;
		}
		pumpBrightness();
	}

	async function pressBrightnessKey(name) {
		var data = await api("/action/" + name, {
			method: "POST",
			body: JSON.stringify({ text: null })
		});
		if (!data.ok) {
			throw new Error(data.message || "Failed");
		}
		await new Promise(function (resolve) {
			setTimeout(resolve, 40);
		});
	}

	function setBrightness(percent) {
		percent = clampPercent(percent);
		state.brightnessLevel = percent;
		els.brightnessRange.value = String(percent);
		els.brightnessValue.textContent = percent + "%";
		if (blockedBySpectate()) {
			return;
		}
		if (brightnessApiAvailable === false) {
			fallbackSetBrightness(percent);
			return;
		}
		brightnessPending = percent;
		flushBrightness();
	}

	// Legacy key-step path, used only when the direct API is
	// unavailable (or a direct set just failed). Seeded from the last
	// readback via state.brightnessSteps; the 20x-down calibration
	// dive only happens here, never when the API works.
	async function fallbackSetBrightness(percent) {
		if (blockedBySpectate()) {
			return;
		}
		if (brightnessBusy) {
			return;
		}
		brightnessBusy = true;
		state.brightnessLevel = percent;
		els.brightnessRange.value = String(percent);
		els.brightnessValue.textContent = percent + "%";
		setStatus("busy", "Setting brightness to " + percent + "%...");
		var targetSteps = Math.round((percent / 100) * 16);
		try {
			if (state.brightnessSteps === null) {
				// Level unknown (no readback from the Mac): calibrate
				// at minimum once, then step up to the target. Later
				// changes only press the delta from the tracked level,
				// so the screen no longer dives to black every time.
				for (var i = 0; i < 20; i++) {
					await pressBrightnessKey("brightness_down");
				}
				for (var j = 0; j < targetSteps; j++) {
					await pressBrightnessKey("brightness_up");
				}
			} else if (targetSteps > state.brightnessSteps) {
				for (
					var up = state.brightnessSteps;
					up < targetSteps;
					up++
				) {
					await pressBrightnessKey("brightness_up");
				}
			} else {
				for (
					var down = state.brightnessSteps;
					down > targetSteps;
					down--
				) {
					await pressBrightnessKey("brightness_down");
				}
			}
			state.brightnessSteps = targetSteps;
			setStatus("ok", "Brightness set toward " + percent + "%");
		} catch (err) {
			// Partway failures lose track of the level; recalibrate
			// on the next attempt.
			state.brightnessSteps = null;
			setStatus(
				"err",
				err.message || "Could not set brightness."
			);
		} finally {
			brightnessBusy = false;
		}
	}

	function openGuide() {
		clear(els.guideContent);
		renderGuideInto(els.guideContent);
		els.guideModal.hidden = false;
		renderNav("more");
	}

	function closeGuide() {
		els.guideModal.hidden = true;
		renderNav();
	}

	function openMenu() {
		renderMenu();
		els.menuModal.hidden = false;
		renderNav("settings");
	}

	function closeMenu() {
		els.menuModal.hidden = true;
		renderNav();
	}

	function navSectionFor(group) {
		if (group === "@scenes") {
			return "scenes";
		}
		if (group === "@backup") {
			return "backup";
		}
		if (
			group === "@home" ||
			group === "@receive" ||
			!isSpecialPage(group)
		) {
			return "home";
		}
		return "more";
	}

	function renderNav(active) {
		var known = {
			home: true,
			scenes: true,
			backup: true,
			more: true,
			settings: true
		};
		var section =
			active && known[active]
				? active
				: navSectionFor(state.group);
		var buttons = els.bottomNav.querySelectorAll(".nav-btn");
		for (var i = 0; i < buttons.length; i++) {
			var button = buttons[i];
			var on = button.getAttribute("data-nav") === section;
			button.classList.toggle("active", on);
			if (on) {
				button.setAttribute("aria-current", "page");
			} else {
				button.removeAttribute("aria-current");
			}
		}
		if (els.topMenu) {
			var menuButtons =
				els.topMenu.querySelectorAll("[data-nav]");
			for (var j = 0; j < menuButtons.length; j++) {
				var item = menuButtons[j];
				var itemOn =
					item.getAttribute("data-nav") === section;
				item.classList.toggle("active", itemOn);
				if (itemOn) {
					item.setAttribute("aria-current", "page");
				} else {
					item.removeAttribute("aria-current");
				}
			}
		}
	}

	// Shared by the bottom navbar and the top-right menu, so both jump
	// to a section in exactly the same way.
	function goToNavSection(section) {
		function leaveMinimal() {
			if (state.view.minimal) {
				setViewFlag("minimal", false);
			}
		}
		if (section === "home") {
			leaveMinimal();
			selectPage("@home");
		} else if (section === "scenes") {
			leaveMinimal();
			selectPage("@scenes");
		} else if (section === "backup") {
			leaveMinimal();
			selectPage("@backup");
		} else if (section === "more") {
			leaveMinimal();
			selectPage("@more");
		} else if (section === "settings") {
			openMenu();
		}
	}

	function setTopMenuOpen(open) {
		if (!els.fsMenuBtn || !els.topMenu) {
			return;
		}
		els.topMenu.hidden = !open;
		els.fsMenuBtn.setAttribute(
			"aria-expanded",
			open ? "true" : "false"
		);
	}

	function loadView() {
		var view = {
			minimal: false,
			quick: true,
			status: true,
			descriptions: true,
			hiddenGroups: DEFAULT_VIEW.hiddenGroups.slice()
		};
		try {
			var raw = JSON.parse(
				localStorage.getItem(VIEW_KEY) || "null"
			);
			if (raw && typeof raw === "object") {
				view.minimal = !!raw.minimal;
				view.quick = raw.quick !== false;
				view.status = raw.status !== false;
				view.descriptions = raw.descriptions !== false;
				if (Array.isArray(raw.hiddenGroups)) {
					view.hiddenGroups = raw.hiddenGroups
						.map(function (group) {
							return String(group);
						})
						.slice(0, 50);
				}
			}
		} catch (err) {}
		return view;
	}

	function saveView() {
		try {
			localStorage.setItem(VIEW_KEY, JSON.stringify(state.view));
		} catch (err) {}
	}

	// Status chips are a phone-local choice, like the view settings:
	// which premade chips show in the strip, plus the System chip's
	// metric subset. Stored under CHIPS_KEY as {chips, sysMetrics};
	// the legacy plain chip-id array still loads (metrics default
	// to all on).
	function loadChips() {
		try {
			var raw = localStorage.getItem(CHIPS_KEY);
			if (!raw) {
				return DEFAULT_CHIPS.slice();
			}
			var parsed = JSON.parse(raw);
			var ids = null;
			if (Array.isArray(parsed)) {
				ids = parsed;
			} else if (
				parsed &&
				typeof parsed === "object" &&
				Array.isArray(parsed.chips)
			) {
				ids = parsed.chips;
				if (Array.isArray(parsed.sysMetrics)) {
					state.sysMetrics = parsed.sysMetrics.filter(
						function (id) {
							return SYS_METRIC_CATALOG.some(
								function (metric) {
									return metric.id === id;
								}
							);
						}
					);
				}
			}
			if (!ids) {
				return DEFAULT_CHIPS.slice();
			}
			return ids.filter(function (id) {
				return CHIP_CATALOG.some(function (chip) {
					return chip.id === id;
				});
			});
		} catch (err) {
			return DEFAULT_CHIPS.slice();
		}
	}

	function saveChips() {
		try {
			localStorage.setItem(
				CHIPS_KEY,
				JSON.stringify({
					chips: state.chips,
					sysMetrics: state.sysMetrics
				})
			);
		} catch (err) {}
	}

	function sysMetricEnabled(id) {
		return state.sysMetrics.indexOf(id) >= 0;
	}

	function toggleSysMetric(id) {
		var index = state.sysMetrics.indexOf(id);
		if (index >= 0) {
			state.sysMetrics.splice(index, 1);
		} else {
			state.sysMetrics.push(id);
		}
		saveChips();
		updateSysChip();
		renderChips();
	}

	function chipEnabled(id) {
		return state.chips.indexOf(id) >= 0;
	}

	function applyChips() {
		CHIP_CATALOG.forEach(function (chip) {
			var el = document.getElementById(CHIP_DOM[chip.id]);
			if (el) {
				el.hidden = !chipEnabled(chip.id);
			}
		});
		if (chipEnabled("sys")) {
			startSysPolling();
		} else {
			stopSysPolling();
		}
	}

	// /system-info polling for the System chip (and its sheet). Runs
	// only while the chip is enabled and the app is visible; the
	// Stats/System page has its own separate timer.
	var sysPollTimer = null;
	var sysPollBusy = false;

	function stopSysPolling() {
		if (sysPollTimer) {
			clearInterval(sysPollTimer);
			sysPollTimer = null;
		}
	}

	function startSysPolling() {
		if (sysPollTimer) {
			return;
		}
		pollSysInfo();
		sysPollTimer = setInterval(pollSysInfo, 5000);
	}

	async function pollSysInfo() {
		if (
			sysPollBusy ||
			!state.token ||
			els.app.hidden ||
			document.visibilityState === "hidden" ||
			!chipEnabled("sys")
		) {
			return;
		}
		sysPollBusy = true;
		try {
			var info = await api("/system-info");
			state.systemInfo = info;
			updateSysChip();
			refreshSysSheet();
		} catch (err) {
			// Keep the last good chip text; the strip already
			// shows connection problems via the status poll.
		} finally {
			sysPollBusy = false;
		}
	}

	function updateSysChip() {
		if (!els.chipSys) {
			return;
		}
		var info = state.systemInfo || {};
		var parts = [];
		if (
			sysMetricEnabled("cpu") &&
			typeof info.cpu_percent === "number"
		) {
			parts.push(info.cpu_percent + "%");
		}
		if (
			sysMetricEnabled("ram") &&
			typeof info.memory_percent === "number"
		) {
			parts.push(info.memory_percent + "%");
		}
		if (
			sysMetricEnabled("cpuTemp") &&
			typeof info.cpu_temp_c === "number"
		) {
			parts.push(Math.round(info.cpu_temp_c) + "\u00b0");
		}
		if (
			sysMetricEnabled("gpuTemp") &&
			typeof info.gpu_temp_c === "number"
		) {
			parts.push(Math.round(info.gpu_temp_c) + "\u00b0");
		}
		setStatusChip(
			els.chipSys,
			els.sysText,
			parts.length ? parts.join(" \u00b7 ") : "Sys --"
		);
	}

	// Battery sheet: big %, state, time remaining, power source.
	// Desktop machines (no battery) show the No-battery state.
	function formatBatteryTime(seconds, toFull) {
		var totalMins = Math.round(seconds / 60);
		var hours = Math.floor(totalMins / 60);
		return (
			"~" +
			hours +
			" h " +
			(totalMins % 60) +
			" min to " +
			(toFull ? "full" : "empty")
		);
	}

	function refreshBatterySheet() {
		if (!els.batteryModal || els.batteryModal.hidden) {
			return;
		}
		var status = state.status || {};
		var percent =
			typeof status.battery === "number" ? status.battery : null;
		var source = status.battery_source || null;
		els.batteryBig.textContent =
			percent === null ? "\u2014" : percent + "%";
		var stateWord;
		if (percent === null) {
			stateWord = "No battery";
		} else if (source === "ac") {
			stateWord = percent >= 100 ? "Charged" : "Charging";
		} else if (source === "battery") {
			stateWord = "Discharging";
		} else if (percent >= 100) {
			stateWord = "Charged";
		} else {
			stateWord = status.charging ? "Charging" : "Discharging";
		}
		els.batteryState.textContent = stateWord;
		if (percent === null) {
			els.batteryTime.textContent = "\u2014";
		} else if (typeof status.battery_seconds === "number") {
			els.batteryTime.textContent = formatBatteryTime(
				status.battery_seconds,
				source === "ac" || status.charging === true
			);
		} else {
			els.batteryTime.textContent = "Calculating\u2026";
		}
		els.batterySource.textContent =
			source === "ac"
				? "Plugged in (AC)"
				: source === "battery"
					? "On battery"
					: "\u2014";
	}

	function openBattery() {
		els.batteryModal.hidden = false;
		refreshBatterySheet();
	}

	function closeBattery() {
		els.batteryModal.hidden = true;
	}

	// System sheet: the Stats page numbers as a compact detail list.
	function sysTempText(value) {
		return typeof value === "number"
			? Math.round(value) + "\u00b0C"
			: "\u2014";
	}

	function sysBytes(value) {
		return typeof value === "number" ? fmtBytes(value) : "\u2014";
	}

	function refreshSysSheet() {
		if (!els.sysModal || els.sysModal.hidden) {
			return;
		}
		clear(els.sysDetails);
		var info = state.systemInfo;
		if (!info) {
			els.sysDetails.appendChild(infoRow("System", "Loading\u2026"));
			return;
		}
		var cpuParts = [];
		if (typeof info.cpu_percent === "number") {
			cpuParts.push(info.cpu_percent + "%");
		}
		if (typeof info.cpu_cores === "number") {
			cpuParts.push(info.cpu_cores + " cores");
		}
		if (Array.isArray(info.cpu_load) && info.cpu_load.length) {
			cpuParts.push("load " + info.cpu_load.join(" / "));
		}
		els.sysDetails.appendChild(
			infoRow("CPU", cpuParts.join(" \u00b7 ") || "\u2014")
		);
		els.sysDetails.appendChild(
			infoRow("CPU temp", sysTempText(info.cpu_temp_c))
		);
		els.sysDetails.appendChild(
			infoRow("GPU temp", sysTempText(info.gpu_temp_c))
		);
		els.sysDetails.appendChild(
			infoRow(
				"Fans",
				Array.isArray(info.fans_rpm) && info.fans_rpm.length
					? info.fans_rpm
							.map(function (rpm) {
								return Math.round(rpm);
							})
							.join(" \u00b7 ") + " RPM"
					: "\u2014"
			)
		);
		var memoryParts = [];
		if (typeof info.memory_percent === "number") {
			memoryParts.push(info.memory_percent + "%");
		}
		if (typeof info.memory_used === "number") {
			memoryParts.push(
				sysBytes(info.memory_used) +
					" of " +
					sysBytes(info.memory_total)
			);
		}
		els.sysDetails.appendChild(
			infoRow("Memory", memoryParts.join(" \u00b7 ") || "\u2014")
		);
		els.sysDetails.appendChild(
			infoRow("Free memory", sysBytes(info.memory_free))
		);
		els.sysDetails.appendChild(
			infoRow("Wired memory", sysBytes(info.memory_wired))
		);
		els.sysDetails.appendChild(
			infoRow(
				"Compressed memory",
				sysBytes(info.memory_compressed)
			)
		);
		els.sysDetails.appendChild(
			infoRow(
				"Swap",
				typeof info.memory_swap_total === "number"
					? sysBytes(info.memory_swap_used || 0) +
						" of " +
						sysBytes(info.memory_swap_total)
					: "\u2014"
			)
		);
		var diskParts = [];
		if (typeof info.disk_percent === "number") {
			diskParts.push(info.disk_percent + "%");
		}
		if (typeof info.disk_free === "number") {
			diskParts.push(sysBytes(info.disk_free) + " free");
		}
		els.sysDetails.appendChild(
			infoRow("Disk", diskParts.join(" \u00b7 ") || "\u2014")
		);
		els.sysDetails.appendChild(
			infoRow(
				"Uptime",
				typeof info.uptime_seconds === "number"
					? fmtUptime(info.uptime_seconds)
					: "\u2014"
			)
		);
		els.sysDetails.appendChild(
			infoRow("Computer", info.computer || "\u2014")
		);
		els.sysDetails.appendChild(
			infoRow("macOS", info.macos || "\u2014")
		);
	}

	function openSysSheet() {
		els.sysModal.hidden = false;
		refreshSysSheet();
		pollSysInfo();
	}

	function closeSysSheet() {
		els.sysModal.hidden = true;
	}

	// Shared info sheet for the remaining chips: what the chip shows,
	// its current text, and the relevant live detail.
	function openChipInfo(id) {
		var chip = null;
		CHIP_CATALOG.forEach(function (entry) {
			if (entry.id === id) {
				chip = entry;
			}
		});
		els.chipInfoTitle.textContent = chip ? chip.label : "Status";
		clear(els.chipInfoLines);
		if (chip) {
			els.chipInfoLines.appendChild(infoRow("Shows", chip.detail));
		}
		var textEls = {
			reach: els.reachText,
			vol: els.volText,
			battery: els.batteryText,
			now: els.nowText,
			output: els.outputText,
			access: els.accessText,
			terminal: els.terminalText,
			transfer: els.transferText,
			sys: els.sysText
		};
		var live = textEls[id] ? textEls[id].textContent : "";
		els.chipInfoLines.appendChild(infoRow("Now", live || "\u2014"));
		var status = state.status || {};
		if (id === "reach") {
			els.chipInfoLines.appendChild(
				infoRow(
					"Detail",
					status.locked === true
						? "Locked"
						: status.locked === false
							? "Unlocked"
							: "Unknown"
				)
			);
		} else if (id === "access") {
			var role = state.deviceStatus || state.role;
			els.chipInfoLines.appendChild(
				infoRow(
					"Your access",
					role === "admin"
						? "Master (admin)"
						: role === "spectate"
							? "Spectate (view-only)"
							: role
								? "Trusted device"
								: "\u2014"
				)
			);
		} else if (id === "terminal") {
			els.chipInfoLines.appendChild(
				infoRow(
					"Detail",
					state.terminal
						? "On (admin devices only)"
						: "Off"
				)
			);
		} else if (id === "transfer") {
			var transfer = status.transfer;
			els.chipInfoLines.appendChild(
				infoRow(
					"Waiting file",
					transfer && transfer.name ? transfer.name : "None"
				)
			);
		}
		els.chipInfoModal.hidden = false;
	}

	function closeChipInfo() {
		els.chipInfoModal.hidden = true;
	}

	function renderChips() {
		clear(els.chipsList);
		CHIP_CATALOG.forEach(function (chip) {
			var on = chipEnabled(chip.id);
			var row = makeNode(
				"button",
				"view-row" + (on ? " on" : ""),
				""
			);
			row.type = "button";
			row.title = chip.detail;
			row.setAttribute("aria-pressed", on ? "true" : "false");
			row.appendChild(makeNode("span", "view-dot", ""));
			row.appendChild(makeNode("span", "view-name", chip.label));
			row.appendChild(
				makeNode("span", "view-state", on ? "Shown" : "Hidden")
			);
			row.addEventListener("click", function () {
				toggleChip(chip.id);
			});
			els.chipsList.appendChild(row);
			if (chip.id === "sys" && on) {
				SYS_METRIC_CATALOG.forEach(function (metric) {
					var metricOn = sysMetricEnabled(metric.id);
					var sub = makeNode(
						"button",
						"view-row chip-sub" + (metricOn ? " on" : ""),
						""
					);
					sub.type = "button";
					sub.setAttribute(
						"aria-pressed",
						metricOn ? "true" : "false"
					);
					sub.appendChild(makeNode("span", "view-dot", ""));
					sub.appendChild(
						makeNode("span", "view-name", metric.label)
					);
					sub.appendChild(
						makeNode(
							"span",
							"view-state",
							metricOn ? "Shown" : "Hidden"
						)
					);
					sub.addEventListener("click", function () {
						toggleSysMetric(metric.id);
					});
					els.chipsList.appendChild(sub);
				});
			}
		});
	}

	function toggleChip(id) {
		var index = state.chips.indexOf(id);
		if (index >= 0) {
			state.chips.splice(index, 1);
		} else {
			state.chips.push(id);
		}
		saveChips();
		applyChips();
		applyViewState();
		renderChips();
	}

	function openChips() {
		renderChips();
		els.chipsModal.hidden = false;
	}

	function closeChips() {
		els.chipsModal.hidden = true;
	}

	function isGroupVisible(group) {
		return state.view.hiddenGroups.indexOf(group) < 0;
	}

	function applyViewState() {
		els.app.classList.toggle("minimal-view", state.view.minimal);
		els.app.classList.toggle(
			"no-descriptions",
			state.view.descriptions === false
		);
		applyChips();
		els.statusStrip.hidden =
			!state.view.status || state.chips.length === 0;
		// Section tabs show on Home and on group pages, not on other
		// special pages (Scenes, Backup, ...) or in minimal view.
		els.tabs.hidden =
			state.view.minimal ||
			(isSpecialPage(state.group) && state.group !== "@home");
		els.grid.hidden = state.view.minimal;
		if (state.view.minimal) {
			els.filterbar.hidden = true;
		}
	}

	// Keep the current page valid: a hidden or gone group (and the Admin
	// pseudo-section when it has no actions) falls back to Home.
	function normalizeGroup() {
		if (!state.group || isSpecialPage(state.group)) {
			return;
		}
		var valid =
			state.group === "Admin"
				? hasDangerActions()
				: visibleActionGroups().indexOf(state.group) >= 0;
		if (!valid) {
			state.group = "@home";
			try {
				localStorage.setItem(GROUP_KEY, state.group);
			} catch (err) {}
		}
	}

	function setViewFlag(name, value) {
		state.view[name] = !!value;
		if (name === "minimal" && state.view.minimal) {
			state.view.quick = true;
			state.view.status = true;
			state.group = "@home";
			try {
				localStorage.setItem(GROUP_KEY, "@home");
			} catch (err) {}
		}
		saveView();
		applyViewState();
		renderQuick();
		renderNav();
		renderGrid();
		renderView();
	}

	function toggleGroup(group) {
		var index = state.view.hiddenGroups.indexOf(group);
		if (index >= 0) {
			state.view.hiddenGroups.splice(index, 1);
		} else {
			state.view.hiddenGroups.push(group);
		}
		saveView();
		normalizeGroup();
		applyViewState();
		renderQuick();
		renderNav();
		renderGrid();
		renderView();
	}

	function showAllGroups() {
		state.view.hiddenGroups = [];
		saveView();
		normalizeGroup();
		applyViewState();
		renderQuick();
		renderNav();
		renderGrid();
		renderView();
	}

	function setToggle(button, on) {
		button.classList.toggle("on", on);
		button.setAttribute("aria-pressed", on ? "true" : "false");
	}

	function renderView() {
		clear(els.viewGroups);
		state.groups.forEach(function (group) {
			var on = isGroupVisible(group);
			var row = makeNode("button", "view-row" + (on ? " on" : ""), "");
			row.type = "button";
			row.setAttribute("aria-pressed", on ? "true" : "false");
			row.appendChild(makeNode("span", "view-dot", ""));
			row.appendChild(makeNode("span", "view-name", group));
			row.appendChild(
				makeNode("span", "view-state", on ? "Shown" : "Hidden")
			);
			row.addEventListener("click", function () {
				toggleGroup(group);
			});
			els.viewGroups.appendChild(row);
		});
		setToggle(els.viewMinimal, state.view.minimal);
		setToggle(els.viewQuick, state.view.quick);
		setToggle(els.viewStatus, state.view.status);
		setToggle(els.viewDescriptions, state.view.descriptions);
		setToggle(els.viewDensity, state.density === "compact");
		els.viewAll.disabled = state.view.hiddenGroups.length === 0;
	}

	function openView() {
		renderView();
		els.viewModal.hidden = false;
	}

	function closeView() {
		els.viewModal.hidden = true;
	}

	function visibleActionGroups() {
		return state.groups.filter(function (group) {
			if (!isGroupVisible(group)) {
				return false;
			}
			return state.actions.some(function (action) {
				return (
					action.group === group &&
					!isHidden(action.name) &&
					!isPinned(action.name) &&
					!isDangerAction(action.name) &&
					(state.showAll || !isMenuAction(action.name))
				);
			});
		});
	}

	function setStatusChip(chip, textNode, text, kind) {
		textNode.textContent = text;
		chip.className =
			"status-chip" + (kind ? " " + kind : "");
	}

	function pingAudioContext() {
		if (!state.audioContext) {
			var Ctx =
				window.AudioContext || window.webkitAudioContext;
			if (!Ctx) {
				return null;
			}
			try {
				state.audioContext = new Ctx();
			} catch (err) {
				return null;
			}
		}
		return state.audioContext;
	}

	// iOS only lets a page play audio after a gesture. Prime the context on
	// the first tap so a later "Ping phone" can actually make a sound.
	function primePingAudio() {
		if (state.alertsPrimed) {
			return;
		}
		state.alertsPrimed = true;
		var ctx = pingAudioContext();
		if (ctx && ctx.state === "suspended") {
			ctx.resume().catch(function () {});
		}
	}
	document.addEventListener("pointerdown", primePingAudio, {
		once: true
	});

	function playPingTone() {
		var ctx = pingAudioContext();
		if (!ctx) {
			return;
		}
		var run = function () {
			var now = ctx.currentTime;
			for (var i = 0; i < 3; i++) {
				var start = now + i * 0.36;
				var osc = ctx.createOscillator();
				var gain = ctx.createGain();
				osc.type = "sine";
				osc.frequency.setValueAtTime(880, start);
				gain.gain.setValueAtTime(0.0001, start);
				gain.gain.exponentialRampToValueAtTime(
					0.28,
					start + 0.02
				);
				gain.gain.exponentialRampToValueAtTime(
					0.0001,
					start + 0.3
				);
				osc.connect(gain);
				gain.connect(ctx.destination);
				osc.start(start);
				osc.stop(start + 0.32);
			}
		};
		if (ctx.state === "suspended") {
			ctx.resume().then(run).catch(function () {});
		} else {
			run();
		}
	}

	function ringPhone(message) {
		var note = message || "Your Mac is pinging this phone.";
		if (navigator.vibrate) {
			try {
				navigator.vibrate([300, 150, 300, 150, 600]);
			} catch (err) {}
		}
		playPingTone();
		try {
			if (
				window.Notification &&
				Notification.permission === "granted"
			) {
				new Notification("MacSide ping", {
					body: note,
					tag: "macside-ping"
				});
			}
		} catch (err) {}
		var text = "\uD83D\uDD14 " + note;
		els.statusText.textContent = text;
		els.statusText.className = "status-text warn";
		els.statusTime.textContent = new Date().toLocaleTimeString([], {
			hour: "2-digit",
			minute: "2-digit"
		});
		setTimeout(function () {
			if (els.statusText.textContent === text) {
				setStatus(state.token ? "ok" : "", "Ready");
			}
		}, 6000);
	}

	function rememberPingId(id) {
		if (!id || id === state.lastPingId) {
			return;
		}
		state.lastPingId = id;
		try {
			localStorage.setItem("macsideLastPing", String(id));
		} catch (err) {}
	}

	function handlePhonePing(data) {
		var ping = data && data.phone_ping;
		if (!ping || typeof ping.id !== "number") {
			return;
		}
		if (
			ping.active &&
			ping.id !== state.lastPingId
		) {
			rememberPingId(ping.id);
			ringPhone(ping.message);
			return;
		}
		if (!ping.active) {
			// Expired while offline: remember it so reconnecting does not ring
			// for an old request.
			rememberPingId(ping.id);
		}
	}

	// Media chip: only the first 6 characters of the track title (no
	// artist, no ellipsis, no Paused prefix). Paused shows the same
	// text with the warn kind; nothing playing shows "Idle". The full
	// title/artist stays on the now-playing card.
	function setNowChip() {
		var now = state.nowPlaying;
		var text;
		var kind = "";
		if (!now || !now.title) {
			text = "Idle";
		} else {
			text = Array.from(now.title).slice(0, 6).join("");
			if (!now.playing) {
				kind = "warn";
			}
		}
		setStatusChip(els.chipNow, els.nowText, text, kind);
	}

	async function pollStatus() {
		if (
			!state.token ||
			state.statusBusy ||
			els.app.hidden
		) {
			return;
		}
		state.statusBusy = true;
		try {
			var data = await api("/status");
			var prevTransfer = state.status && state.status.transfer;
			var prevToken = prevTransfer ? prevTransfer.token : "";
			state.status = data;
			refreshPlayerVolumeFromStatus();
			refreshVolumeSheetFromStatus();
			refreshBatterySheet();
			handlePhonePing(data);
			var nextTransfer = data && data.transfer;
			var nextToken = nextTransfer ? nextTransfer.token : "";
			if (
				!state.receiveBusy &&
				state.group === "@receive" &&
				prevToken !== nextToken
			) {
				renderReceiveFromMac();
			}
			setStatusChip(
				els.chipReach,
				els.reachText,
				data.locked === true
					? "Locked"
					: data.locked === false
						? "Unlocked"
						: "Mac --",
				data.locked === true
					? "warn"
					: data.locked === false
						? "on"
						: ""
			);
			if (data.muted === true) {
				setStatusChip(els.chipVol, els.volText, "Muted", "warn");
			} else if (typeof data.volume === "number") {
				setStatusChip(
					els.chipVol,
					els.volText,
					"Vol " + data.volume + "%"
				);
			} else {
				setStatusChip(els.chipVol, els.volText, "Vol --");
			}
			if (typeof data.battery === "number") {
				var level = data.battery;
				var kind =
					level <= 15 ? "off" : level <= 30 ? "warn" : "";
				setStatusChip(
					els.chipBattery,
					els.batteryText,
					"Battery " +
						level +
						"%" +
						(data.charging ? " +" : ""),
					kind
				);
			} else {
				setStatusChip(
					els.chipBattery,
					els.batteryText,
					"No battery"
				);
			}
			setNowChip();
			if (typeof data.audio_output === "string" && data.audio_output) {
				state.currentOutput = data.audio_output;
			}
			setStatusChip(
				els.chipOutput,
				els.outputText,
				data.audio_output ? data.audio_output : "Output --"
			);
			var access = data.device_status || data.role;
			if (access === "admin") {
				setStatusChip(
					els.chipAccess,
					els.accessText,
					"Master",
					"on"
				);
			} else if (access === "spectate") {
				setStatusChip(
					els.chipAccess,
					els.accessText,
					"Spectate",
					"warn"
				);
			} else if (access) {
				setStatusChip(els.chipAccess, els.accessText, "Trusted");
			} else {
				setStatusChip(els.chipAccess, els.accessText, "Access --");
			}
			if (typeof data.terminal === "boolean") {
				setStatusChip(
					els.chipTerminal,
					els.terminalText,
					data.terminal ? "Terminal on" : "Terminal off",
					data.terminal ? "warn" : ""
				);
			} else {
				setStatusChip(
					els.chipTerminal,
					els.terminalText,
					"Terminal --"
				);
			}
			if (data.transfer && data.transfer.name) {
				setStatusChip(
					els.chipTransfer,
					els.transferText,
					data.transfer.name,
					"on"
				);
			} else {
				setStatusChip(
					els.chipTransfer,
					els.transferText,
					"No file waiting"
				);
			}
			// Permission or Terminal-setting changes made on the Mac
			// show up here (/status reports this request's role).
			// Reload the action set so spectate/admin UI applies
			// immediately instead of on the next page refresh. Older
			// servers omit these fields; then nothing changes.
			if (
				typeof data.role === "string" &&
				(data.role !== state.role ||
					(data.device_status &&
						data.device_status !== state.deviceStatus) ||
					(typeof data.terminal === "boolean" &&
						data.terminal !== state.terminal))
			) {
				await loadActions();
				return;
			}
			updateTileStates();
			if (state.group === "Media" || chipEnabled("now")) {
				pollNowPlaying();
			}
		} catch (err) {
			if (err && err.status === 401) {
				// Revoked (or no longer accepted): let loadActions
				// show the lock screen instead of sitting on a
				// stale panel that only says Offline.
				await loadActions();
				return;
			}
			setStatusChip(
				els.chipReach,
				els.reachText,
				"Offline",
				"off"
			);
		} finally {
			state.statusBusy = false;
		}
	}

	function startStatusPolling() {
		stopStatusPolling();
		pollStatus();
		state.statusPoll = setInterval(pollStatus, 3000);
	}

	function stopStatusPolling() {
		if (state.statusPoll) {
			clearInterval(state.statusPoll);
			state.statusPoll = null;
		}
		setStatusChip(els.chipReach, els.reachText, "Mac --");
	}

	// Save battery and Mac CPU: do not poll while the phone screen is off
	// or the tab is backgrounded; resume when it becomes visible again.
	document.addEventListener("visibilitychange", function () {
		if (document.visibilityState === "hidden") {
			stopStatusPolling();
			stopSysPolling();
		} else if (!els.app.hidden && state.token) {
			startStatusPolling();
			if (chipEnabled("sys")) {
				startSysPolling();
			}
		}
	});

	var els = {
		app: $("#app"),
		lock: $("#lock"),
		quick: $("#quick"),
		statusStrip: $("#statusStrip"),
		tabs: $("#tabs"),
		grid: $("#grid"),
		statusText: $("#statusText"),
		statusTime: $("#statusTime"),
		chipReach: $("#chipReach"),
		reachText: $("#reachText"),
		chipVol: $("#chipVol"),
		volText: $("#volText"),
		chipBattery: $("#chipBattery"),
		batteryText: $("#batteryText"),
		chipNow: $("#chipNow"),
		nowText: $("#nowText"),
		chipOutput: $("#chipOutput"),
		outputText: $("#outputText"),
		chipAccess: $("#chipAccess"),
		accessText: $("#accessText"),
		chipTerminal: $("#chipTerminal"),
		terminalText: $("#terminalText"),
		chipTransfer: $("#chipTransfer"),
		transferText: $("#transferText"),
		chipSys: $("#chipSys"),
		sysText: $("#sysText"),
		batteryModal: $("#batteryModal"),
		batteryBig: $("#batteryBig"),
		batteryState: $("#batteryState"),
		batteryTime: $("#batteryTime"),
		batterySource: $("#batterySource"),
		batteryClose: $("#batteryClose"),
		sysModal: $("#sysModal"),
		sysDetails: $("#sysDetails"),
		sysClose: $("#sysClose"),
		chipInfoModal: $("#chipInfoModal"),
		chipInfoTitle: $("#chipInfoTitle"),
		chipInfoLines: $("#chipInfoLines"),
		chipInfoClose: $("#chipInfoClose"),
		filterInput: $("#filterInput"),
		filterClear: $("#filterClear"),
		filterCount: $("#filterCount"),
		filterbar: $("#filterbar"),
		themeBtn: $("#themeBtn"),
		themeModal: $("#themeModal"),
		themeList: $("#themeList"),
		themeClose: $("#themeClose"),
		topFullscreen: $("#topFullscreen"),
		topTerminal: $("#topTerminal"),
		fsMenuBtn: $("#fsMenuBtn"),
		topMenu: $("#topMenu"),
		lockError: $("#lockError"),
		lockIntro: $("#lockIntro"),
		lockDivider: $("#lockDivider"),
		lockHint: $("#lockHint"),
		tokenInput: $("#tokenInput"),
		unlockBtn: $("#unlockBtn"),
		deviceName: $("#deviceName"),
		requestBtn: $("#requestBtn"),
		bottomNav: $("#bottomNav"),
		fsBar: $("#fsBar"),
		fsSearchBtn: $("#fsSearchBtn"),
		fsExitBtn: $("#fsExitBtn"),
		viewModal: $("#viewModal"),
		viewGroups: $("#viewGroups"),
		viewMinimal: $("#viewMinimal"),
		viewQuick: $("#viewQuick"),
		viewStatus: $("#viewStatus"),
		viewDensity: $("#viewDensity"),
		viewDescriptions: $("#viewDescriptions"),
		viewAll: $("#viewAll"),
		viewClose: $("#viewClose"),
		brightnessModal: $("#brightnessModal"),
		brightnessRange: $("#brightnessRange"),
		brightnessValue: $("#brightnessValue"),
		brightnessClose: $("#brightnessClose"),
		volumeModal: $("#volumeModal"),
		volumeRange: $("#volumeRange"),
		volumeValue: $("#volumeValue"),
		volumeMute: $("#volumeMute"),
		volumeClose: $("#volumeClose"),
		playerModal: $("#playerModal"),
		playerList: $("#playerList"),
		playerVolumeRow: $("#playerVolumeRow"),
		playerVolume: $("#playerVolume"),
		playerVolumeValue: $("#playerVolumeValue"),
		outputPickerModal: $("#outputPickerModal"),
		outputPickerList: $("#outputPickerList"),
		outputPickerClose: $("#outputPickerClose"),
		guideModal: $("#guideModal"),
		guideContent: $("#guideContent"),
		guideClose: $("#guideClose"),
		menuModal: $("#menuModal"),
		menuActions: $("#menuActions"),
		menuView: $("#menuView"),
		menuDevices: $("#menuDevices"),
		menuLayout: $("#menuLayout"),
		menuApps: $("#menuApps"),
		menuScripts: $("#menuScripts"),
		menuChips: $("#menuChips"),
		chipsModal: $("#chipsModal"),
		chipsList: $("#chipsList"),
		chipsClose: $("#chipsClose"),
		menuTheme: $("#menuTheme"),
		menuTerminal: $("#menuTerminal"),
		menuReset: $("#menuReset"),
		menuShowAll: $("#menuShowAll"),
		menuClose: $("#menuClose"),
		devicesModal: $("#devicesModal"),
		devicesMsg: $("#devicesMsg"),
		pendingList: $("#pendingList"),
		approvedList: $("#approvedList"),
		devicesRefresh: $("#devicesRefresh"),
		devicesRevokeAll: $("#devicesRevokeAll"),
		devicesClose: $("#devicesClose"),
		modal: $("#modal"),
		mTitle: $("#mTitle"),
		mMsg: $("#mMsg"),
		mInput: $("#mInput"),
		mSecret: $("#mSecret"),
		mRangeWrap: $("#mRangeWrap"),
		mRange: $("#mRange"),
		mRangeValue: $("#mRangeValue"),
		mOutput: $("#mOutput"),
		mAlt2: $("#mAlt2"),
		mCancel: $("#mCancel"),
		mAlt: $("#mAlt"),
		mOk: $("#mOk"),
		shotModal: $("#shotModal"),
		shotMsg: $("#shotMsg"),
		shotPhoneView: $("#shotPhoneView"),
		shotImage: $("#shotImage"),
		shotChoices: $("#shotChoices"),
		shotPhoneActions: $("#shotPhoneActions"),
		shotCopy: $("#shotCopy"),
		shotSave: $("#shotSave"),
		shotPhone: $("#shotPhone"),
		shotDelete: $("#shotDelete"),
		shotBack: $("#shotBack"),
		shotDone: $("#shotDone"),
		shotClose: $("#shotClose"),
		layoutModal: $("#layoutModal"),
		layoutList: $("#layoutList"),
		layoutReset: $("#layoutReset"),
		layoutClose: $("#layoutClose"),
		appsModal: $("#appsModal"),
		appsMsg: $("#appsMsg"),
		appName: $("#appName"),
		appLabel: $("#appLabel"),
		appGroup: $("#appGroup"),
		appIcon: $("#appIcon"),
		appList: $("#appList"),
		appSuggestions: $("#appSuggestions"),
		appAddBtn: $("#appAddBtn"),
		appSaved: $("#appSaved"),
		appsClose: $("#appsClose"),
		terminalModal: $("#terminalModal"),
		terminalMsg: $("#terminalMsg"),
		terminalSaved: $("#terminalSaved"),
		terminalCommandField: $("#terminalCommandField"),
		terminalCommand: $("#terminalCommand"),
		terminalSaveCmd: $("#terminalSaveCmd"),
		terminalRunCmd: $("#terminalRunCmd"),
		terminalBlank: $("#terminalBlank"),
		terminalClose: $("#terminalClose"),
		scriptsModal: $("#scriptsModal"),
		scriptsMsg: $("#scriptsMsg"),
		scriptName: $("#scriptName"),
		scriptContent: $("#scriptContent"),
		scriptLabel: $("#scriptLabel"),
		scriptGroup: $("#scriptGroup"),
		scriptIcon: $("#scriptIcon"),
		scriptNote: $("#scriptNote"),
		scriptTimeout: $("#scriptTimeout"),
		scriptConfirm: $("#scriptConfirm"),
		scriptSaveBtn: $("#scriptSaveBtn"),
		scriptSaved: $("#scriptSaved"),
		scriptNewBtn: $("#scriptNewBtn"),
		scriptsClose: $("#scriptsClose")
	};

	try {
		state.showAll =
			localStorage.getItem(SHOW_ALL_KEY) === "1";
	} catch (err) {}
	try {
		if (localStorage.getItem(DENSITY_KEY) === "compact") {
			state.density = "compact";
		}
	} catch (err) {}
	// Do not save the Mac-side default here: only an explicit phone choice
	// should create a saved theme, so later default changes still apply.
	applyTheme(currentTheme(), false);
	applyDensity();

	function saveToken(value) {
		state.token = value;
		try {
			localStorage.setItem(TOKEN_KEY, value);
		} catch (err) {}
	}

	function forgetToken() {
		state.token = "";
		try {
			localStorage.removeItem(TOKEN_KEY);
		} catch (err) {}
	}

	function makeDeviceSecret() {
		var bytes = new Uint8Array(16);
		// CSPRNG only. A weak fallback (Math.random) would create a guessable
		// device secret; fail closed instead. Encrypted auth needs
		// window.crypto.getRandomValues anyway, so such a browser can't connect.
		if (!window.crypto || !window.crypto.getRandomValues) {
			throw encryptionUnavailable();
		}
		window.crypto.getRandomValues(bytes);
		return Array.prototype.map
			.call(bytes, function (byte) {
				return ("0" + byte.toString(16)).slice(-2);
			})
			.join("");
	}

	function getDeviceSecret() {
		try {
			var saved = localStorage.getItem(DEVICE_KEY) || "";
			if (/^[0-9a-f]{32,64}$/.test(saved)) {
				return saved;
			}
		} catch (err) {}
		var created = makeDeviceSecret();
		try {
			localStorage.setItem(DEVICE_KEY, created);
		} catch (err) {}
		return created;
	}

	function saveDeviceName(name) {
		try {
			localStorage.setItem(DEVICE_NAME_KEY, name);
		} catch (err) {}
	}

	function suggestedDeviceName() {
		try {
			var saved = (localStorage.getItem(DEVICE_NAME_KEY) || "").trim();
			if (saved) {
				return saved;
			}
		} catch (err) {}
		var ua = navigator.userAgent || "";
		if (/iPad/i.test(ua)) {
			return "iPad";
		}
		if (/iPhone|iPod/i.test(ua)) {
			return "iPhone";
		}
		if (
			/Macintosh/i.test(ua) &&
			(navigator.maxTouchPoints || 0) > 1
		) {
			// iPadOS reports a desktop Mac user agent.
			return "iPad";
		}
		if (/Android/i.test(ua)) {
			return "Android phone";
		}
		if (/Macintosh|Mac OS X/i.test(ua)) {
			return "Mac browser";
		}
		if (/Windows/i.test(ua)) {
			return "Windows browser";
		}
		return "Phone";
	}

	function tokenFromUrl() {
		var url = new URL(window.location.href);
		// Only the fragment is trusted. A query string would put the pairing
		// code or token in the HTTP request and in server/proxy logs. #p= is
		// the short-lived QR pairing code; #t= is kept for older QR images.
		var match = /^#([pt])=([^&]+)/.exec(url.hash || "");
		if (!match) {
			return "";
		}
		var value = decodeURIComponent(match[2]);
		url.hash = "";
		try {
			history.replaceState(null, "", url.pathname + url.search);
		} catch (err) {}
		return value.trim();
	}

	function randomNonce() {
		var bytes = new Uint8Array(16);
		window.crypto.getRandomValues(bytes);
		var out = "";
		for (var i = 0; i < bytes.length; i++) {
			out += ("0" + bytes[i].toString(16)).slice(-2);
		}
		return out;
	}

	async function loadCrypto() {
		try {
			var response = await fetch("/crypto", {
				cache: "no-store"
			});
			if (!response.ok) {
				return false;
			}
			var data = await response.json();
			if (
				data &&
				data.crypto &&
				data.crypto.n &&
				data.crypto.e &&
				data.crypto.scheme === SECRET_SCHEME
			) {
				state.crypto = data.crypto;
				return true;
			}
		} catch (err) {}
		return false;
	}

	function encryptionUnavailable() {
		var error = new Error(ENCRYPTION_ERROR);
		error.encryptionUnavailable = true;
		return error;
	}

	async function authHeaders() {
		if (!state.token) {
			return {};
		}
		if (
			!state.crypto ||
			!state.crypto.n ||
			state.crypto.scheme !== SECRET_SCHEME
		) {
			var ready = await loadCrypto();
			if (!ready) {
				throw encryptionUnavailable();
			}
		}
		try {
			// The token, a timestamp, and a fresh nonce are encrypted together.
			// A sniffer sees only ciphertext, and a captured request cannot be reused.
			var payload =
				state.token +
				"\n" +
				Math.floor(Date.now() / 1000) +
				"\n" +
				randomNonce();
			return {
				"X-MacSide-Auth": encryptSecret(payload),
				"X-MacSide-Enc": SECRET_SCHEME
			};
		} catch (err) {
			throw encryptionUnavailable();
		}
	}

	async function api(path, options) {
		options = options || {};
		var headers = options.headers || {};
		var auth;
		try {
			auth = await authHeaders();
		} catch (err) {
			if (err.encryptionUnavailable) {
				setStatus("err", ENCRYPTION_ERROR);
			}
			throw err;
		}
		Object.keys(auth).forEach(function (key) {
			headers[key] = auth[key];
		});
		if (options.body !== undefined) {
			headers["Content-Type"] = "application/json";
		}
		var response;
		try {
			response = await fetch(path, {
				method: options.method || "GET",
				headers: headers,
				body: options.body,
				cache: "no-store"
			});
		} catch (err) {
			var offline = new Error(
				"Cannot reach the Mac. Is MacSide still running?"
			);
			offline.offline = true;
			throw offline;
		}
		var data = await response.json().catch(function () {
			return null;
		});
		if (
			response.status === 401 &&
			data &&
			data.crypto &&
			!options._cryptoRetry
		) {
			// The server restarted with a new key. Retry once with the fresh key.
			state.crypto = data.crypto;
			options._cryptoRetry = true;
			return api(path, options);
		}
		if (response.status === 401) {
			var authError = new Error(
				(data && data.message) || "Not authorized."
			);
			authError.status = 401;
			throw authError;
		}
		if (!response.ok) {
			var message =
				(data && data.message) ||
				(response.status === 403
					? "The master token is required for this action."
					: "HTTP " + response.status);
			if (response.status === 403 && !(data && data.status === "pending")) {
				setStatus("err", message);
			}
			var httpError = new Error(message);
			httpError.status = response.status;
			httpError.data = data;
			throw httpError;
		}
		return data || {};
	}

	function showLock(message) {
		stopPairPolling();
		stopStatusPolling();
		state.pendingConnect = false;
		els.app.hidden = true;
		els.lock.hidden = false;
		els.lockIntro.textContent =
			"Enter the token printed in the Terminal on your Mac.";
		els.lockIntro.hidden = false;
		els.lockHint.hidden = false;
		els.lockDivider.hidden = false;
		els.tokenInput.hidden = false;
		els.unlockBtn.hidden = false;
		els.deviceName.hidden = false;
		els.lockError.textContent = message || "";
		els.tokenInput.value = state.token || "";
		els.requestBtn.disabled = false;
		els.requestBtn.textContent = "Request access";
		try {
			els.deviceName.value = state.token
				? ""
				: localStorage.getItem(DEVICE_NAME_KEY) || "";
		} catch (err) {
			els.deviceName.value = "";
		}
		if (!state.token) {
			setTimeout(function () {
				els.tokenInput.focus();
			}, 60);
		}
	}

	function showWaiting(message) {
		stopPairPolling();
		stopStatusPolling();
		state.pendingConnect = false;
		els.app.hidden = true;
		els.lock.hidden = false;
		els.lockIntro.textContent =
			"Check your Mac to approve this phone.";
		els.lockIntro.hidden = false;
		els.lockHint.hidden = true;
		els.lockDivider.hidden = true;
		els.tokenInput.hidden = true;
		els.unlockBtn.hidden = true;
		els.deviceName.hidden = true;
		els.lockError.textContent = message || "";
		els.tokenInput.value = "";
		els.deviceName.value = "";
		els.requestBtn.disabled = false;
		els.requestBtn.textContent = "Request again";
	}

	function stopPairPolling() {
		if (state.pairPoll) {
			clearInterval(state.pairPoll);
			state.pairPoll = null;
		}
	}

	// /pair/status reports the device's permission once approved
	// ("trusted"/"spectate"/"admin"); older servers reported the bucket
	// name "approved". Accept all of them — checking only for "approved"
	// meant approval never auto-connected with the status field present
	// and the user had to refresh the page by hand.
	function pairStatusIsApproved(status) {
		return (
			status === "approved" ||
			status === "trusted" ||
			status === "spectate" ||
			status === "admin"
		);
	}

	function startPairPolling() {
		stopPairPolling();
		var pollInFlight = false;
		async function checkPairStatus() {
			if (pollInFlight) {
				return;
			}
			pollInFlight = true;
			try {
				var data = await api("/pair/status");
				if (pairStatusIsApproved(data.status)) {
					stopPairPolling();
					state.pendingConnect = true;
					els.lockError.textContent =
						"Approved on the Mac. Connecting...";
					// Open the panel immediately; the Connect button stays as a
					// fallback if this attempt fails.
					await requestAccess();
				} else if (data.status === "unknown") {
					stopPairPolling();
					forgetToken();
					showLock(
						"Access was denied or revoked. Request access again if you still need it."
					);
				}
				// "pending" (or anything unrecognised): keep waiting.
			} catch (err) {
				// Keep waiting: offline or rate-limited is not a denial.
			} finally {
				pollInFlight = false;
			}
		}
		// Check right away (approval may already have happened between the
		// request being sent and polling starting), then keep checking
		// every 3 seconds until the Mac approves or denies. The server
		// throttles this endpoint per IP, so this stays cheap.
		checkPairStatus();
		state.pairPoll = setInterval(checkPairStatus, 3000);
	}

	async function loadActions() {
		try {
			var data = await api("/actions");
			state.role = data.role || "device";
			state.deviceStatus =
				data.device_status ||
				data.status ||
				(state.role === "spectate"
					? "spectate"
					: state.role === "admin"
						? "admin"
						: "trusted");
			applySpectateUi();
			state.crypto = data.crypto || null;
			state.terminal = !!data.terminal;
			renderTerminalButton();
			state.actions = Array.isArray(data.actions)
				? data.actions
				: [];
			state.scenes = Array.isArray(data.scenes)
				? data.scenes
				: [];
			state.groups = Array.isArray(data.groups)
				? data.groups.slice()
				: [];
			var incoming = data.layout || {};
			state.layout = {
				order: Array.isArray(incoming.order)
					? incoming.order.slice()
					: [],
				hidden: Array.isArray(incoming.hidden)
					? incoming.hidden.slice()
					: [],
				pinned: Array.isArray(incoming.pinned)
					? incoming.pinned.slice()
					: DEFAULT_PINNED.slice()
			};
			if (!state.groups.length) {
				var seen = {};
				state.actions.forEach(function (action) {
					if (!seen[action.group]) {
						seen[action.group] = true;
						state.groups.push(action.group);
					}
				});
			}
			state.view = loadView();
			state.chips = loadChips();
			var saved = "";
			try {
				saved = localStorage.getItem(GROUP_KEY) || "";
			} catch (err) {}
			var specialIds = SPECIAL_PAGES.map(function (page) {
				return page.id;
			});
			state.group =
				specialIds.indexOf(saved) >= 0 ||
				state.groups.indexOf(saved) >= 0 ||
				(saved === "Admin" && hasDangerActions())
					? saved
					: "@home";
			normalizeGroup();
			if (!isSpecialPage(state.group)) {
				state.lastGroup = state.group;
			}
			els.lock.hidden = true;
			els.app.hidden = false;
			renderQuick();
			renderNav();
			renderGrid();
			setStatus("ok", "Ready");
			startStatusPolling();
			return true;
		} catch (err) {
			if (
				err.status === 403 &&
				err.data &&
				err.data.status === "pending"
			) {
				showWaiting(
					"Request sent. Approve it on your Mac and this page will open by itself."
				);
				startPairPolling();
			} else if (err.status === 401) {
				var hadDevice = /^[0-9a-f]{32,64}$/.test(
					state.token
				);
				forgetToken();
				showLock(
					hadDevice
						? "That device is not approved (or its access was revoked)."
						: "That token was not accepted. Check the Terminal on your Mac."
				);
			} else {
				showLock(err.message || "Cannot reach the Mac.");
			}
			return false;
		}
	}

	function setAppsMessage(message, kind) {
		els.appsMsg.textContent = message || "";
		els.appsMsg.className =
			"apps-msg" + (kind ? " " + kind : "");
	}

	function looksLikeWebsite(value) {
		var text = (value || "").trim();
		if (!text || /\s/.test(text)) {
			return false;
		}
		if (/^https?:\/\//i.test(text)) {
			return true;
		}
		return /^[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?(\/.*)?$/i.test(
			text
		);
	}

	function renderSavedApps(items) {
		clear(els.appSaved);
		if (!items.length) {
			var empty = document.createElement("p");
			empty.className = "apps-msg";
			empty.textContent = "No custom apps or websites yet.";
			els.appSaved.appendChild(empty);
			return;
		}
		items.forEach(function (item) {
			var row = document.createElement("div");
			row.className = "saved-item";
			var icon = document.createElement("div");
			icon.className = "saved-icon";
			icon.textContent = item.icon || "\u2022";
			var info = document.createElement("div");
			info.className = "saved-info";
			var name = document.createElement("div");
			name.className = "saved-name";
			name.textContent = item.label || item.app;
			var meta = document.createElement("div");
			meta.className = "saved-meta";
			meta.textContent =
				(looksLikeWebsite(item.app) ? "Website" : "App") +
				" \u00b7 " +
				item.app;
			info.appendChild(name);
			info.appendChild(meta);
			var remove = document.createElement("button");
			remove.type = "button";
			remove.className = "saved-remove";
			remove.textContent = "Remove";
			remove.addEventListener("click", function () {
				removeCustomApp(item.app_id);
			});
			row.appendChild(icon);
			row.appendChild(info);
			row.appendChild(remove);
			els.appSaved.appendChild(row);
		});
	}

	async function refreshAppsManager() {
		var data = await api("/custom-apps");
		renderSavedApps(data.apps || []);
		await loadActions();
	}

	function fillAppList(names) {
		clear(els.appList);
		names.forEach(function (name) {
			var option = document.createElement("option");
			option.value = name;
			els.appList.appendChild(option);
		});
	}

	function renderAppSuggestions() {
		clear(els.appSuggestions);
		var apps = state.installedApps;
		if (!apps.length) {
			els.appSuggestions.hidden = true;
			return;
		}
		var query = els.appName.value.trim().toLowerCase();
		var words = query.split(/\s+/).filter(Boolean);
		var matches;
		if (!words.length) {
			matches = apps.slice(0, 40);
		} else {
			matches = apps.filter(function (name) {
				var lower = name.toLowerCase();
				return words.every(function (word) {
					return lower.indexOf(word) >= 0;
				});
			});
		}
		matches = matches.slice(0, 30);
		if (!matches.length) {
			els.appSuggestions.hidden = true;
			return;
		}
		matches.forEach(function (name) {
			var option = document.createElement("button");
			option.type = "button";
			option.className = "suggestion";
			option.textContent = name;
			option.addEventListener("click", function () {
				els.appName.value = name;
				els.appSuggestions.hidden = true;
				els.appName.focus();
			});
			els.appSuggestions.appendChild(option);
		});
		els.appSuggestions.hidden = false;
	}

	async function openAppsManager() {
		els.appsModal.hidden = false;
		setAppsMessage(
			"Add an installed app or a website URL (http/https). Type part of an app name to see matches.",
			""
		);
		try {
			var data = await api("/installed-apps");
			state.installedApps = Array.isArray(data.apps)
				? data.apps.slice()
				: [];
			fillAppList(state.installedApps);
			els.appSuggestions.hidden = true;
			await refreshAppsManager();
		} catch (err) {
			setAppsMessage(
				err.message || "Could not load apps.",
				"err"
			);
		}
	}

	async function addCustomApp() {
		var app = els.appName.value.trim();
		if (!app) {
			setAppsMessage(
				"Enter an installed app name or a website URL.",
				"err"
			);
			els.appName.focus();
			return;
		}
		els.appAddBtn.disabled = true;
		setAppsMessage("Saving...", "");
		try {
			await api("/custom-apps", {
				method: "POST",
				body: JSON.stringify({
					app: app,
					label: els.appLabel.value.trim(),
					group: els.appGroup.value.trim(),
					icon: els.appIcon.value.trim()
				})
			});
			els.appName.value = "";
			els.appLabel.value = "";
			els.appGroup.value = "";
			els.appIcon.value = "";
			setAppsMessage("Saved. The button is ready.", "ok");
			await refreshAppsManager();
		} catch (err) {
			setAppsMessage(
				err.message || "Could not save the app.",
				"err"
			);
		} finally {
			els.appAddBtn.disabled = false;
		}
	}

	async function removeCustomApp(appId) {
		setAppsMessage("Removing...", "");
		try {
			await api("/custom-apps/delete", {
				method: "POST",
				body: JSON.stringify({ id: appId })
			});
			setAppsMessage("Removed.", "ok");
			await refreshAppsManager();
		} catch (err) {
			setAppsMessage(
				err.message || "Could not remove the app.",
				"err"
			);
		}
	}

	function setScriptsMessage(message, kind) {
		els.scriptsMsg.textContent = message || "";
		els.scriptsMsg.className =
			"apps-msg" + (kind ? " " + kind : "");
	}

	function resetScriptForm() {
		els.scriptName.readOnly = false;
		els.scriptName.value = "";
		els.scriptContent.value = "";
		els.scriptLabel.value = "";
		els.scriptGroup.value = "";
		els.scriptIcon.value = "";
		els.scriptNote.value = "";
		els.scriptTimeout.value = "";
		els.scriptConfirm.checked = false;
	}

	function renderSavedScripts(items) {
		clear(els.scriptSaved);
		if (!items.length) {
			var empty = document.createElement("p");
			empty.className = "apps-msg";
			empty.textContent =
				"No scripts yet. Add one above to get a button.";
			els.scriptSaved.appendChild(empty);
			return;
		}
		items.forEach(function (item) {
			var row = document.createElement("div");
			row.className = "saved-item";
			var icon = document.createElement("div");
			icon.className = "saved-icon";
			icon.textContent = item.icon || "\u2022";
			var info = document.createElement("div");
			info.className = "saved-info";
			var name = document.createElement("div");
			name.className = "saved-name";
			name.textContent = item.label || item.name;
			var meta = document.createElement("div");
			meta.className = "saved-meta";
			meta.textContent =
				item.name +
				" \u00b7 " +
				item.group +
				(item.confirm ? " \u00b7 confirm" : "") +
				(item.approved === false ? " \u00b7 changed on Mac, needs approval" : "");
			info.appendChild(name);
			info.appendChild(meta);
			var actions = document.createElement("div");
			actions.className = "saved-actions";
			if (item.approved === false) {
				var approve = document.createElement("button");
				approve.type = "button";
				approve.className = "saved-remove add";
				approve.textContent = "Approve";
				approve.addEventListener("click", function () {
					approveScript(item.name);
				});
				actions.appendChild(approve);
			}
			var edit = document.createElement("button");
			edit.type = "button";
			edit.className = "saved-remove edit";
			edit.textContent = "Edit";
			edit.addEventListener("click", function () {
				editScript(item.name);
			});
			var remove = document.createElement("button");
			remove.type = "button";
			remove.className = "saved-remove";
			remove.textContent = "Delete";
			remove.addEventListener("click", function () {
				if (remove.dataset.armed !== "1") {
					remove.dataset.armed = "1";
					remove.textContent = "Confirm?";
					setTimeout(function () {
						if (remove.dataset.armed === "1") {
							remove.dataset.armed = "";
							remove.textContent = "Delete";
						}
					}, 5000);
					return;
				}
				deleteScript(item.name);
			});
			actions.appendChild(edit);
			actions.appendChild(remove);
			row.appendChild(icon);
			row.appendChild(info);
			row.appendChild(actions);
			els.scriptSaved.appendChild(row);
		});
	}

	/* ---- Run in Terminal -------------------------------------------------- */

	async function toggleTerminalSetting() {
		if (state.role !== "admin") {
			// The footer status line is behind the Settings sheet, so
			// a setStatus() here would look like nothing happened.
			var required = "The master token is required for this.";
			setStatus("err", required);
			openDialog({
				title: "Master token required",
				message:
					required +
					"\n\nOnly the master token can turn Run in Terminal on or off. This phone is not signed in with the master token.",
				ok: "OK",
				cancel: false
			});
			return;
		}
		var turningOn = !state.terminal;
		var message = turningOn
			? "Enable Run in Terminal?\n\nWARNING: this lets the master token type commands that run as your macOS user. It is a remote shell and weakens MacSide's whitelist-only protection. Approved phones will also be able to run saved scripts in a visible Terminal window.\n\nKeep the master token private and use only on a trusted LAN."
			: "Disable Run in Terminal?\n\nThe >_ button will disappear from the top bar. Saved script buttons will still work.";
		var ok = await openDialog({
			title: turningOn
				? "Enable Terminal access?"
				: "Disable Terminal access?",
			message: message,
			ok: turningOn ? "Enable anyway" : "Disable",
			danger: true
		});
		if (!ok) {
			return;
		}
		try {
			var data = await api("/terminal/enable", {
				method: "POST",
				body: JSON.stringify({ enabled: turningOn })
			});
			await loadActions();
			renderMenu();
			closeMenu();
			setStatus("ok", data.message || "Setting saved.");
		} catch (err) {
			setStatus("err", err.message);
			openDialog({
				title: "Could not save the setting",
				message: err.message || "Failed",
				ok: "OK",
				cancel: false
			});
		}
	}

	var terminalBusy = false;

	function closeTerminal() {
		els.terminalModal.hidden = true;
	}

	function updateTerminalCommandButtons() {
		var hasText = !!els.terminalCommand.value.trim();
		els.terminalRunCmd.disabled = !hasText;
		els.terminalSaveCmd.disabled = !hasText;
	}

	async function openTerminal() {
		if (!state.terminal) {
			setStatus("err", "Terminal access is disabled on this Mac.");
			return;
		}
		var canType = state.role === "admin";
		els.terminalCommandField.hidden = !canType;
		els.terminalSaveCmd.hidden = !canType;
		els.terminalRunCmd.hidden = !canType;
		updateTerminalCommandButtons();
		els.terminalMsg.textContent = canType
			? "Runs commands in a new Rex tab on the Mac (or the next available terminal), as your Mac user. Only the master token may type a command."
			: "Runs scripts in a new Rex tab on the Mac (or the next available terminal). Typed commands need the master token.";
		clear(els.terminalSaved);
		els.terminalSaved.appendChild(
			makeNode("div", "page-card", "Loading scripts...")
		);
		els.terminalModal.hidden = false;
		try {
			var data = await api("/scripts");
			renderTerminalScripts(
				Array.isArray(data.scripts) ? data.scripts : []
			);
		} catch (err) {
			clear(els.terminalSaved);
			els.terminalSaved.appendChild(
				makeNode(
					"div",
					"page-card",
					"Could not load scripts: " + err.message
				)
			);
		}
	}

	function renderTerminalScripts(items) {
		clear(els.terminalSaved);
		if (!items.length) {
			els.terminalSaved.appendChild(
				makeNode(
					"div",
					"page-card",
					"No saved scripts yet. Add one in Settings \u203a Scripts."
				)
			);
			return;
		}
		items.forEach(function (item) {
			var row = document.createElement("div");
			row.className = "saved-item";
			var icon = document.createElement("div");
			icon.className = "saved-icon";
			icon.textContent = item.icon || "\u2022";
			var info = document.createElement("div");
			info.className = "saved-info";
			var name = document.createElement("div");
			name.className = "saved-name";
			name.textContent = item.label || item.name;
			var meta = document.createElement("div");
			meta.className = "saved-meta";
			meta.textContent = item.name + " \u00b7 " + item.group;
			info.appendChild(name);
			info.appendChild(meta);
			var run = document.createElement("button");
			run.type = "button";
			run.className = "terminal-run";
			run.textContent = "Run";
			run.addEventListener("click", function () {
				runSavedInTerminal(
					item.action || item.name,
					name.textContent
				);
			});
			row.appendChild(icon);
			row.appendChild(info);
			row.appendChild(run);
			els.terminalSaved.appendChild(row);
		});
	}

	async function runSavedInTerminal(name, label) {
		var ok = await openDialog({
			title: "Run in Terminal",
			message:
				"Open a Terminal window on the Mac and run\n" +
				label +
				"\n\nThe script runs as your Mac user.",
			ok: "Run in Terminal",
			danger: true
		});
		if (!ok) {
			return;
		}
		await postTerminal(
			{ mode: "saved", name: name },
			"Running " + label + " in Terminal..."
		);
	}

	function runBlankTerminal() {
		return postTerminal({ mode: "blank" }, "Opening Terminal...");
	}

	async function runTerminalCommand() {
		var command = els.terminalCommand.value;
		if (!command.trim()) {
			setStatus("err", "Enter a command first.");
			return;
		}
		var ok = await openDialog({
			title: "Run command in Terminal",
			message:
				"This runs arbitrary code on your Mac as your user in a new Rex tab:\n\n" +
				command +
				"\n\nOnly continue if you typed this yourself.",
			ok: "Run command",
			danger: true
		});
		if (!ok) {
			return;
		}
		var text;
		try {
			text = encryptCommand(command);
		} catch (err) {
			setStatus("err", err.message);
			return;
		}
		var result = await postTerminal(
			{
				mode: "command",
				enc: SECRET_SCHEME,
				text: text
			},
			"Running command in Terminal..."
		);
		if (result && result.ok) {
			setStatus(
				"ok",
				"Command opened in a new tab. Tap Save command as script to reuse it."
			);
		}
	}

	async function saveTerminalCommand() {
		if (state.role !== "admin") {
			setStatus("err", "The master token is required to save commands.");
			return;
		}
		var command = els.terminalCommand.value;
		if (!command.trim()) {
			setStatus("err", "Run or enter a command first.");
			return;
		}
		var label = await openDialog({
			title: "Save command as script",
			message:
				"Give this command a button name. It will be saved on the Mac and appear under Saved scripts. Any approved phone can run it in a terminal.",
			input: true,
			placeholder: "Check disk space",
			ok: "Save script"
		});
		if (!label || !label.trim()) {
			return;
		}
		var text;
		try {
			text = encryptCommand(command);
		} catch (err) {
			setStatus("err", err.message);
			return;
		}
		try {
			var data = await api("/terminal/save", {
				method: "POST",
				body: JSON.stringify({
					enc: SECRET_SCHEME,
					text: text,
					label: label.trim()
				})
			});
			var scripts = await api("/scripts");
			renderTerminalScripts(
				Array.isArray(scripts.scripts) ? scripts.scripts : []
			);
			await loadActions();
			setStatus("ok", data.message || "Saved as a script.");
		} catch (err) {
			setStatus("err", err.message);
		}
	}

	async function postTerminal(body, busyStatus) {
		if (terminalBusy) {
			return null;
		}
		terminalBusy = true;
		setStatus("busy", busyStatus);
		try {
			var data = await api("/terminal", {
				method: "POST",
				body: JSON.stringify(body)
			});
			setStatus("ok", data.message || "Opened in Terminal.");
			return data;
		} catch (err) {
			setStatus("err", err.message);
			return null;
		} finally {
			terminalBusy = false;
		}
	}

	function encryptCommand(value) {
		var info = state.crypto || {};
		if (!info.n || !info.e || typeof BigInt === "undefined") {
			throw new Error("Encryption is unavailable. Reload the panel.");
		}
		var modulus = BigInt("0x" + info.n);
		var size = Math.ceil(modulus.toString(2).length / 8);
		var maxBytes = size - OAEP_SHA256_OVERHEAD;
		if (maxBytes < 1) {
			throw new Error("Encryption is unavailable. Reload the panel.");
		}
		var encoder = new TextEncoder();
		var parts = [];
		var chunk = "";
		var used = 0;
		for (var i = 0; i < value.length; ) {
			var point = value.codePointAt(i);
			var letter = String.fromCodePoint(point);
			var width = encoder.encode(letter).length;
			if (used + width > maxBytes) {
				parts.push(chunk);
				chunk = "";
				used = 0;
			}
			chunk += letter;
			used += width;
			i += letter.length;
		}
		if (chunk) {
			parts.push(chunk);
		}
		return parts.map(encryptSecret);
	}

	async function refreshScriptsManager() {
		var data = await api("/scripts");
		state.scripts = Array.isArray(data.scripts)
			? data.scripts.slice()
			: [];
		renderSavedScripts(state.scripts);
		await loadActions();
	}

	async function openScriptsManager() {
		els.scriptsModal.hidden = false;
		resetScriptForm();
		setScriptsMessage(
			"Scripts run with your Mac user privileges. Only the master token can add or edit them; approved phones can run them.",
			""
		);
		try {
			await refreshScriptsManager();
		} catch (err) {
			setScriptsMessage(
				err.message || "Could not load scripts.",
				"err"
			);
		}
	}

	function editScript(filename) {
		var item = null;
		state.scripts.forEach(function (candidate) {
			if (candidate.name === filename) {
				item = candidate;
			}
		});
		if (!item) {
			setScriptsMessage(
				"That script is no longer on the Mac.",
				"err"
			);
			return;
		}
		els.scriptName.readOnly = true;
		els.scriptName.value = item.name || "";
		els.scriptContent.value = item.content || "";
		els.scriptLabel.value = item.label || "";
		els.scriptGroup.value =
			item.group === "Scripts" ? "" : item.group || "";
		els.scriptIcon.value =
			item.icon === "\u26a1\ufe0f" ? "" : item.icon || "";
		els.scriptNote.value = (item.note || "").startsWith(
			"Runs your script "
		)
			? ""
			: item.note || "";
		els.scriptTimeout.value =
			item.timeout && item.timeout !== 60
				? String(item.timeout)
				: "";
		els.scriptConfirm.checked = !!item.confirm;
		setScriptsMessage(
			"Editing " + item.name + ". Save to update it.",
			""
		);
		els.scriptName.scrollIntoView({
			block: "start",
			behavior: "smooth"
		});
		els.scriptContent.focus();
	}

	async function saveScript() {
		var filename = els.scriptName.value.trim();
		var content = els.scriptContent.value;
		if (!filename) {
			setScriptsMessage(
				"Enter a filename ending in .sh or .py.",
				"err"
			);
			els.scriptName.focus();
			return;
		}
		if (!content.trim()) {
			setScriptsMessage(
				"Paste the script contents first.",
				"err"
			);
			els.scriptContent.focus();
			return;
		}
		els.scriptSaveBtn.disabled = true;
		setScriptsMessage("Saving...", "");
		try {
			await api("/scripts", {
				method: "POST",
				body: JSON.stringify({
					filename: filename,
					content: content,
					label: els.scriptLabel.value.trim(),
					group: els.scriptGroup.value.trim(),
					icon: els.scriptIcon.value.trim(),
					note: els.scriptNote.value.trim(),
					timeout: els.scriptTimeout.value,
					confirm: els.scriptConfirm.checked
				})
			});
			resetScriptForm();
			setScriptsMessage(
				"Saved. The button is ready.",
				"ok"
			);
			await refreshScriptsManager();
		} catch (err) {
			setScriptsMessage(
				err.message || "Could not save the script.",
				"err"
			);
		} finally {
			els.scriptSaveBtn.disabled = false;
		}
	}

	async function approveScript(filename) {
		setScriptsMessage("Approving...", "");
		try {
			await api("/scripts/approve", {
				method: "POST",
				body: JSON.stringify({ filename: filename })
			});
			setScriptsMessage("Approved " + filename + ".", "ok");
			await loadActions();
			await refreshScriptsManager();
		} catch (err) {
			setScriptsMessage(
				err.message || "Could not approve the script.",
				"err"
			);
		}
	}

	async function deleteScript(filename) {
		setScriptsMessage("Removing...", "");
		try {
			await api("/scripts/delete", {
				method: "POST",
				body: JSON.stringify({ filename: filename })
			});
			resetScriptForm();
			setScriptsMessage("Removed " + filename + ".", "ok");
			await refreshScriptsManager();
		} catch (err) {
			setScriptsMessage(
				err.message || "Could not remove the script.",
				"err"
			);
		}
	}

	async function requestAccess() {
		if (state.pendingConnect) {
			state.pendingConnect = false;
			els.requestBtn.disabled = true;
			els.lockError.textContent = "Connecting...";
			try {
				await loadActions();
			} catch (err) {
				state.pendingConnect = true;
				els.requestBtn.disabled = false;
				els.requestBtn.textContent = "Connect";
				els.lockError.textContent =
					err.message || "Could not connect.";
			}
			return;
		}
		var name = els.deviceName.value.trim() || suggestedDeviceName();
		els.deviceName.value = name;
		var secret = getDeviceSecret();
		saveDeviceName(name);
		els.requestBtn.disabled = true;
		els.lockError.textContent = "Sending request...";
		try {
			var data = await api("/pair/request", {
				method: "POST",
				body: JSON.stringify({ secret: secret, name: name })
			});
			saveToken(secret);
			if (data.status === "approved") {
				state.pendingConnect = true;
				els.lockError.textContent =
					"Approved. Tap Connect to finish.";
				els.requestBtn.disabled = false;
				els.requestBtn.textContent = "Connect";
				return;
			}
			showWaiting(
				"Request sent. Approve it on your Mac and this page will open by itself."
			);
			startPairPolling();
		} catch (err) {
			els.requestBtn.disabled = false;
			els.lockError.textContent =
				err.message || "Could not send the request.";
		}
	}

	function renderDeviceRows(node, items, actions) {
		clear(node);
		if (!items.length) {
			var empty = document.createElement("p");
			empty.className = "apps-msg";
			empty.textContent = "None.";
			node.appendChild(empty);
			return;
		}
		items.forEach(function (item) {
			var row = document.createElement("div");
			row.className = "saved-item";
			var info = document.createElement("div");
			info.className = "saved-info";
			var name = document.createElement("div");
			name.className = "saved-name";
			name.textContent = item.name || "Unnamed device";
			var meta = document.createElement("div");
			meta.className = "saved-meta";
			var when = item.at
				? new Date(item.at * 1000).toLocaleDateString()
				: "";
			var parts = [item.masked];
			if (when) {
				parts.push("added " + when);
			}
			if (item.last_seen && item.last_seen !== item.at) {
				parts.push(
					"last seen " +
						new Date(item.last_seen * 1000).toLocaleDateString()
				);
			}
			if (item.expires_at) {
				parts.push(
					"expires " +
						new Date(item.expires_at * 1000).toLocaleDateString()
				);
			}
			meta.textContent = parts.join(" · ");
			info.appendChild(name);
			info.appendChild(meta);
			row.appendChild(info);
			actions.forEach(function (action) {
				var button = document.createElement("button");
				button.type = "button";
				button.className =
					"saved-remove" +
					(action.kind === "approve" ? " add" : "");
				button.textContent = action.label;
				button.addEventListener("click", function () {
					deviceAction(action.kind, item.secret);
				});
				row.appendChild(button);
			});
			node.appendChild(row);
		});
	}

	async function loadDevices() {
		els.devicesMsg.textContent = "Loading...";
		els.devicesMsg.className = "apps-msg";
		try {
			var data = await api("/devices");
			renderDeviceRows(
				els.pendingList,
				data.pending || [],
				[
					{ kind: "approve", label: "Approve" },
					{ kind: "deny", label: "Deny" }
				]
			);
			renderDeviceRows(
				els.approvedList,
				data.approved || [],
				[{ kind: "revoke", label: "Revoke" }]
			);
			els.devicesMsg.textContent =
				"Only approved devices can connect to this Mac.";
			els.devicesMsg.className = "apps-msg";
		} catch (err) {
			els.devicesMsg.textContent =
				err.message || "Could not load devices.";
			els.devicesMsg.className = "apps-msg err";
		}
	}

	async function deviceAction(kind, secret) {
		els.devicesMsg.textContent = "Working...";
		els.devicesMsg.className = "apps-msg";
		try {
			var data = await api("/pair/" + kind, {
				method: "POST",
				body: JSON.stringify({ secret: secret })
			});
			els.devicesMsg.textContent =
				"Done: " + (data.status || kind) + ".";
			els.devicesMsg.className = "apps-msg ok";
			await loadDevices();
		} catch (err) {
			els.devicesMsg.textContent =
				err.message || "Could not update the device.";
			els.devicesMsg.className = "apps-msg err";
		}
	}

	async function unlock() {
		var value = els.tokenInput.value.trim();
		if (!value) {
			els.lockError.textContent =
				"Enter the token printed in the Terminal.";
			return;
		}
		saveToken(value);
		els.unlockBtn.disabled = true;
		els.lockError.textContent = "Connecting...";
		var ok = await loadActions();
		els.unlockBtn.disabled = false;
		if (ok) {
			saveToken(value);
		}
	}

	async function startQrPairing(masterToken) {
		// The QR carries a short-lived pairing code (or, for older QR images,
		// the master token). It is only used to prove the scan and to send
		// this pairing request. The Mac still has to approve it, and the
		// phone keeps only its own device secret afterwards.
		var secret = getDeviceSecret();
		var name = suggestedDeviceName();
		saveDeviceName(name);
		forgetToken();
		state.token = masterToken;
		showWaiting("Sending the pairing request to your Mac...");
		els.requestBtn.disabled = true;
		els.requestBtn.textContent = "Waiting for Mac...";
		try {
			var data = await api("/pair/request", {
				method: "POST",
				body: JSON.stringify({ secret: secret, name: name })
			});
			forgetToken();
			saveToken(secret);
			if (data.status === "approved") {
				state.pendingConnect = true;
				await requestAccess();
				return;
			}
			showWaiting(
				"Pairing request sent. Approve it on your Mac and this page will open by itself."
			);
			els.requestBtn.disabled = true;
			els.requestBtn.textContent = "Waiting for Mac...";
			startPairPolling();
		} catch (err) {
			forgetToken();
			showLock(err.message || "Could not send the pairing request.");
			els.deviceName.value = name;
		}
	}

	async function boot() {
		var fromUrl = tokenFromUrl();
		if (fromUrl) {
			// QR/setup link: pair automatically, but never log in as admin.
			// The Mac still has to approve the request.
			await startQrPairing(fromUrl);
			return;
		}
		try {
			state.token = localStorage.getItem(TOKEN_KEY) || "";
		} catch (err) {
			state.token = "";
		}
		if (!state.token) {
			showLock("");
			return;
		}
		els.lockError.textContent = "Connecting...";
		await loadCrypto();
		await loadActions();
	}

	function groupColor(group) {
		var index = state.groups.indexOf(group);
		return PALETTE[
			(index < 0 ? 0 : index) % PALETTE.length
		];
	}

	function isHidden(name) {
		return state.layout.hidden.indexOf(name) >= 0;
	}

	function isPinned(name) {
		return state.layout.pinned.indexOf(name) >= 0;
	}

	function makeInfoBadge(action) {
		var badge = document.createElement("span");
		badge.className = "tile-info";
		badge.textContent = "i";
		badge.setAttribute("role", "button");
		badge.setAttribute("tabindex", "0");
		badge.setAttribute(
			"aria-label",
			"About " + action.label
		);
		badge.title = action.note || action.label;
		function open(event) {
			if (event) {
				event.stopPropagation();
				event.preventDefault();
			}
			showActionInfo(action);
		}
		badge.addEventListener("click", open);
		badge.addEventListener("keydown", function (event) {
			if (event.key === "Enter" || event.key === " ") {
				open(event);
			}
		});
		return badge;
	}

	// ---- Extra pages ------------------------------------------------------
	function makeNode(tag, className, text) {
		var node = document.createElement(tag);
		if (className) {
			node.className = className;
		}
		if (text !== undefined && text !== null) {
			node.textContent = text;
		}
		return node;
	}

	function findAction(name) {
		for (var i = 0; i < state.actions.length; i++) {
			if (state.actions[i].name === name) {
				return state.actions[i];
			}
		}
		return null;
	}

	function isSpecialPage(id) {
		return SPECIAL_PAGES.some(function (page) {
			return page.id === id;
		});
	}

	function pageButton(label, kind, handler) {
		var button = makeNode(
			"button",
			"btn " + (kind || "ghost"),
			label
		);
		button.type = "button";
		button.addEventListener("click", handler);
		return button;
	}

	function pageHero(kicker, title, subtitle, buttons) {
		var hero = makeNode("div", "page-hero");
		hero.appendChild(
			makeNode("span", "page-kicker", kicker)
		);
		hero.appendChild(makeNode("h2", "page-title", title));
		hero.appendChild(makeNode("p", "page-sub", subtitle));
		if (buttons && buttons.length) {
			var row = makeNode("div", "page-actions");
			buttons.forEach(function (button) {
				row.appendChild(button);
			});
			hero.appendChild(row);
		}
		return hero;
	}

	function selectPage(id) {
		if (state.filter) {
			state.filter = "";
			els.filterInput.value = "";
		}
		els.filterCount.hidden = true;
		els.filterClear.hidden = true;
		if (state.group === id) {
			renderGrid();
			renderNav();
			requestAnimationFrame(function () {
				var scroller = document.querySelector("main");
				if (scroller) {
					scroller.scrollTop = 0;
				}
			});
			return;
		}
		state.group = id;
		state.subgroup = id === "@receive" ? "Receive from Mac" : "";
		if (!isSpecialPage(id)) {
			state.lastGroup = id;
		}
		try {
			localStorage.setItem(GROUP_KEY, id);
		} catch (err) {}
		renderNav();
		renderGrid();
		requestAnimationFrame(function () {
			var scroller = document.querySelector("main");
			if (scroller) {
				scroller.scrollTop = 0;
			}
		});
	}

	function renderSpecialPage(id) {
		if (id === "@home") {
			renderHomePage();
		} else if (id === "@more") {
			renderMorePage();
		} else if (id === "@receive") {
			renderReceiveFromMac();
		} else if (id === "@scenes") {
			renderScenesPage();
		} else if (id === "@sound") {
			renderSoundPage();
		} else if (id === "@find") {
			renderFindPage();
		} else if (id === "@system") {
			renderSystemPage();
		} else if (id === "@clipboard") {
			renderClipboardPage();
		} else if (id === "@stats") {
			renderStatsPage();
		} else if (id === "@backup") {
			renderBackupPage();
		} else if (id === "@history") {
			renderHistoryPage();
		}
	}

	// Live subtitle for tiles that mirror Mac state. Data comes from the
	// existing /status and /now-playing polls; unknown state stays empty.
	// (There is no Wi-Fi SSID in /status, so the Wi-Fi tile has no subtitle.)
	function tileStateText(action) {
		var status = state.status || {};
		switch (action.name) {
			case "volume_set":
			case "volume_mute":
				if (typeof status.volume === "number") {
					return status.muted
						? "Muted · " + status.volume + "%"
						: "Volume " + status.volume + "%";
				}
				return "";
			case "battery_status":
				if (typeof status.battery === "number") {
					return (
						"Battery " +
						status.battery +
						"%" +
						(status.charging ? " · Charging" : "")
					);
				}
				return "";
			case "play_pause":
			case "next_track":
			case "previous_track": {
				var now = state.nowPlaying;
				if (!now) {
					return "";
				}
				if (!now.playing) {
					return "Nothing playing";
				}
				return [now.title, now.artist]
					.filter(Boolean)
					.join(" · ");
			}
			case "audio_output_current":
			case "audio_output_next":
			case "audio_output_list":
			case "audio_output_select":
				return state.currentOutput || "";
			default:
				return "";
		}
	}

	function updateTileStates() {
		var nodes = els.grid.querySelectorAll("[data-state-for]");
		for (var i = 0; i < nodes.length; i++) {
			var action = findAction(
				nodes[i].getAttribute("data-state-for")
			);
			nodes[i].textContent = action
				? tileStateText(action)
				: "";
		}
	}

	// Set when a long-press drag ends: the click that follows the drop
	// must not run the dragged (or any other) tile. Checked in the tile
	// click path and by a one-shot capture suppressor (see drag code).
	var dragSuppressClickUntil = 0;

	function buildActionTile(action, useQuickLabel, showGroupTag) {
		var button = document.createElement("button");
		button.type = "button";
		button.className =
			"action" +
			(isDangerAction(action.name) ? " danger" : "");
		button.style.setProperty(
			"--accent",
			groupColor(action.group)
		);
		button.setAttribute("data-action", action.name);

		var icon = document.createElement("span");
		icon.className = "ico";
		icon.setAttribute("aria-hidden", "true");
		icon.textContent = action.icon || "•";

		var label = document.createElement("span");
		label.className = "lbl";
		label.textContent = useQuickLabel
			? QUICK_LABELS[action.name] || action.label
			: action.label;

		button.appendChild(icon);
		button.appendChild(label);
		var stateSpan = document.createElement("span");
		stateSpan.className = "action-state";
		stateSpan.setAttribute("data-state-for", action.name);
		stateSpan.textContent = tileStateText(action);
		button.appendChild(stateSpan);
		if (action.note) {
			var note = document.createElement("span");
			note.className = "action-note";
			note.textContent = action.note;
			button.appendChild(note);
		}
		if (showGroupTag) {
			var tag = document.createElement("span");
			tag.className = "group-tag";
			tag.textContent = action.group;
			button.appendChild(tag);
		}
		button.appendChild(makeInfoBadge(action));
		button.addEventListener("click", function () {
			if (Date.now() < dragSuppressClickUntil) {
				return;
			}
			runAction(action, button);
		});
		return button;
	}

	function makePlainTile(iconText, labelText, noteText, groupName, handler) {
		var tile = makeNode("button", "action");
		tile.type = "button";
		tile.style.setProperty("--accent", groupColor(groupName));
		var icon = makeNode("span", "ico", iconText);
		icon.setAttribute("aria-hidden", "true");
		tile.appendChild(icon);
		tile.appendChild(makeNode("span", "lbl", labelText));
		if (noteText) {
			tile.appendChild(
				makeNode("span", "action-note", noteText)
			);
		}
		tile.addEventListener("click", handler);
		return tile;
	}

	// ---- Long-press drag to reorder --------------------------------------
	// Hold a real action tile ~450ms to arm it, then drag it within its
	// own segment (same group + subgroup subsection, or the Pinned row
	// on Home). Search results, Admin, plain tiles and spectate devices
	// never arm. Movement before the timer fires cancels arming, so a
	// tap still runs the action and a scroll still scrolls.
	var DRAG_HOLD_MS = 450;
	var DRAG_MOVE_TOLERANCE = 10;
	var dragState = null;

	function dragTileFromEvent(event) {
		var target = event.target;
		if (!target || !target.closest) {
			return null;
		}
		if (target.closest(".tile-info")) {
			return null;
		}
		return target.closest(".action[data-drag-kind]");
	}

	function dragSegmentTiles(tile) {
		var kind = tile.getAttribute("data-drag-kind");
		var group = tile.getAttribute("data-drag-group");
		var sub = tile.getAttribute("data-drag-sub");
		var nodes = els.grid.querySelectorAll(".action[data-drag-kind]");
		var tiles = [];
		for (var i = 0; i < nodes.length; i++) {
			var node = nodes[i];
			if (node.getAttribute("data-drag-kind") !== kind) {
				continue;
			}
			if (
				kind === "group" &&
				(node.getAttribute("data-drag-group") !== group ||
					node.getAttribute("data-drag-sub") !== sub)
			) {
				continue;
			}
			tiles.push(node);
		}
		return tiles;
	}

	function dragSnapshotRects(tiles) {
		return tiles.map(function (tile) {
			var rect = tile.getBoundingClientRect();
			return {
				tile: tile,
				name: tile.getAttribute("data-action"),
				rect: {
					left: rect.left,
					top: rect.top,
					right: rect.right,
					bottom: rect.bottom,
					width: rect.width,
					height: rect.height
				}
			};
		});
	}

	function suppressDragClick() {
		dragSuppressClickUntil = Date.now() + 700;
		var timer = setTimeout(function () {
			document.removeEventListener("click", handler, true);
		}, 700);
		function handler(event) {
			event.stopPropagation();
			event.preventDefault();
			clearTimeout(timer);
			document.removeEventListener("click", handler, true);
		}
		document.addEventListener("click", handler, true);
	}

	function dragCleanupDom(current) {
		if (current.timer) {
			clearTimeout(current.timer);
			current.timer = null;
		}
		if (
			current.placeholder &&
			current.placeholder.parentNode
		) {
			current.placeholder.parentNode.removeChild(
				current.placeholder
			);
		}
		els.grid.classList.remove("drag-active");
		if (current.tile) {
			current.tile.classList.remove("dragging-tile");
			try {
				if (
					current.tile.hasPointerCapture &&
					current.tile.hasPointerCapture(current.pointerId)
				) {
					current.tile.releasePointerCapture(
						current.pointerId
					);
				}
			} catch (err) {}
			if (current.tile.parentNode === document.body) {
				document.body.removeChild(current.tile);
			}
		}
	}

	function cancelPendingDrag() {
		if (!dragState) {
			return;
		}
		if (dragState.timer) {
			clearTimeout(dragState.timer);
		}
		dragState = null;
	}

	function cancelArmedDrag() {
		var current = dragState;
		if (!current) {
			return;
		}
		dragState = null;
		dragCleanupDom(current);
		suppressDragClick();
		renderGrid();
	}

	function dragPositionPlaceholder(current) {
		var placeholder = current.placeholder;
		if (!placeholder) {
			return;
		}
		if (!current.valid) {
			if (placeholder.parentNode) {
				placeholder.parentNode.removeChild(placeholder);
			}
			return;
		}
		var siblings = current.tiles.filter(function (tile) {
			return tile !== current.tile;
		});
		if (current.insertIndex >= siblings.length) {
			var last = siblings[siblings.length - 1];
			if (last) {
				els.grid.insertBefore(placeholder, last.nextSibling);
			} else {
				els.grid.appendChild(placeholder);
			}
		} else {
			els.grid.insertBefore(
				placeholder,
				siblings[current.insertIndex]
			);
		}
	}

	function dragInsertionIndex(current, x, y) {
		var snaps = current.snapshot.filter(function (entry) {
			return entry.tile !== current.tile;
		});
		for (var i = 0; i < snaps.length; i++) {
			var rect = snaps[i].rect;
			if (y < rect.top) {
				return i;
			}
			if (y <= rect.bottom && x < rect.left + rect.width / 2) {
				return i;
			}
		}
		return snaps.length;
	}

	function dragPointerValid(current, x, y) {
		var pad = 48;
		var bounds = current.bounds;
		return (
			x >= bounds.left - pad &&
			x <= bounds.right + pad &&
			y >= bounds.top - pad &&
			y <= bounds.bottom + pad
		);
	}

	function dragRefreshInsertion(current, x, y) {
		current.valid = dragPointerValid(current, x, y);
		if (current.valid) {
			current.insertIndex = dragInsertionIndex(current, x, y);
		}
		dragPositionPlaceholder(current);
	}

	function dragAutoScroll(current, event) {
		var scroller = document.querySelector("main");
		if (!scroller) {
			return;
		}
		var edge = 60;
		var delta;
		if (event.clientY < edge) {
			delta = -18;
		} else if (event.clientY > window.innerHeight - edge) {
			delta = 18;
		} else {
			return;
		}
		var before = scroller.scrollTop;
		scroller.scrollTop = before + delta;
		var actual = scroller.scrollTop - before;
		if (!actual) {
			return;
		}
		current.snapshot.forEach(function (entry) {
			entry.rect.top -= actual;
			entry.rect.bottom -= actual;
		});
		current.bounds.top -= actual;
		current.bounds.bottom -= actual;
		dragRefreshInsertion(current, event.clientX, event.clientY);
	}

	function armDrag(current) {
		if (dragState !== current || current.phase !== "pending") {
			return;
		}
		if (
			isSpectate() ||
			state.filter.trim() ||
			!current.tile.parentNode
		) {
			cancelPendingDrag();
			return;
		}
		var tile = current.tile;
		var tiles = dragSegmentTiles(tile);
		if (tiles.indexOf(tile) < 0) {
			cancelPendingDrag();
			return;
		}
		var rect = tile.getBoundingClientRect();
		current.phase = "armed";
		current.tiles = tiles;
		current.snapshot = dragSnapshotRects(tiles);
		current.originalNames = tiles.map(function (entry) {
			return entry.getAttribute("data-action");
		});
		current.bounds = {
			left: rect.left,
			top: rect.top,
			right: rect.right,
			bottom: rect.bottom
		};
		current.snapshot.forEach(function (entry) {
			current.bounds.left = Math.min(
				current.bounds.left,
				entry.rect.left
			);
			current.bounds.top = Math.min(
				current.bounds.top,
				entry.rect.top
			);
			current.bounds.right = Math.max(
				current.bounds.right,
				entry.rect.right
			);
			current.bounds.bottom = Math.max(
				current.bounds.bottom,
				entry.rect.bottom
			);
		});
		current.armX = current.lastX;
		current.armY = current.lastY;
		current.valid = true;
		current.insertIndex = tiles.indexOf(tile);
		var placeholder = document.createElement("div");
		placeholder.className = "action drag-placeholder";
		placeholder.setAttribute("aria-hidden", "true");
		placeholder.style.height = rect.height + "px";
		current.placeholder = placeholder;
		els.grid.insertBefore(placeholder, tile);
		document.body.appendChild(tile);
		tile.classList.add("dragging-tile");
		tile.style.position = "fixed";
		tile.style.left = rect.left + "px";
		tile.style.top = rect.top + "px";
		tile.style.width = rect.width + "px";
		tile.style.height = rect.height + "px";
		tile.style.margin = "0";
		tile.style.zIndex = "1000";
		els.grid.classList.add("drag-active");
		try {
			tile.setPointerCapture(current.pointerId);
		} catch (err) {}
		if (navigator.vibrate) {
			try {
				navigator.vibrate(10);
			} catch (err) {}
		}
		dragPositionPlaceholder(current);
	}

	function commitGroupDrag(name, withoutNames, insertIndex) {
		var index = -1;
		var action = null;
		for (var i = 0; i < state.actions.length; i++) {
			if (state.actions[i].name === name) {
				index = i;
				action = state.actions[i];
				break;
			}
		}
		if (!action) {
			return;
		}
		state.actions.splice(index, 1);
		function findIndex(targetName) {
			for (var j = 0; j < state.actions.length; j++) {
				if (state.actions[j].name === targetName) {
					return j;
				}
			}
			return -1;
		}
		if (insertIndex < withoutNames.length) {
			var beforeIndex = findIndex(withoutNames[insertIndex]);
			state.actions.splice(
				beforeIndex < 0 ? state.actions.length : beforeIndex,
				0,
				action
			);
		} else if (withoutNames.length) {
			var afterIndex = findIndex(
				withoutNames[withoutNames.length - 1]
			);
			state.actions.splice(
				afterIndex < 0
					? state.actions.length
					: afterIndex + 1,
				0,
				action
			);
		} else {
			state.actions.splice(index, 0, action);
		}
	}

	function commitPinnedDrag(newVisibleNames) {
		var slots = [];
		for (
			var i = 0;
			i < state.layout.pinned.length && slots.length < 6;
			i++
		) {
			var name = state.layout.pinned[i];
			if (findAction(name) && !isHidden(name)) {
				slots.push(i);
			}
		}
		if (!slots.length) {
			// Rendered pinned tiles came from the fallback defaults,
			// which are not in layout.pinned yet: materialise them.
			state.layout.pinned = newVisibleNames.slice();
			return;
		}
		slots.forEach(function (slot, order) {
			if (order < newVisibleNames.length) {
				state.layout.pinned[slot] = newVisibleNames[order];
			}
		});
	}

	function finishDragDrop(current) {
		var name = current.name;
		var kind = current.kind;
		var withoutNames = current.snapshot
			.filter(function (entry) {
				return entry.tile !== current.tile;
			})
			.map(function (entry) {
				return entry.name;
			});
		var newNames = withoutNames.slice();
		if (current.valid) {
			newNames.splice(current.insertIndex, 0, name);
		}
		var unchanged =
			!current.valid ||
			newNames.join("\n") === current.originalNames.join("\n");
		dragState = null;
		dragCleanupDom(current);
		suppressDragClick();
		if (unchanged) {
			renderGrid();
			return;
		}
		try {
			if (kind === "pinned") {
				commitPinnedDrag(newNames);
			} else {
				commitGroupDrag(name, withoutNames, current.insertIndex);
			}
		} catch (err) {
			renderGrid();
			return;
		}
		saveLayout();
	}

	els.grid.addEventListener("pointerdown", function (event) {
		if (dragState) {
			return;
		}
		if (event.pointerType === "mouse" && event.button !== 0) {
			return;
		}
		var tile = dragTileFromEvent(event);
		if (!tile || isSpectate() || state.filter.trim()) {
			return;
		}
		if (state.group === "Admin") {
			return;
		}
		var name = tile.getAttribute("data-action");
		if (!name || name.charAt(0) === "@" || !findAction(name)) {
			return;
		}
		dragState = {
			phase: "pending",
			pointerId: event.pointerId,
			tile: tile,
			name: name,
			kind: tile.getAttribute("data-drag-kind"),
			startX: event.clientX,
			startY: event.clientY,
			lastX: event.clientX,
			lastY: event.clientY,
			timer: null,
			placeholder: null,
			tiles: [],
			snapshot: [],
			originalNames: [],
			bounds: null,
			valid: true,
			insertIndex: 0,
			armX: 0,
			armY: 0
		};
		var current = dragState;
		current.timer = setTimeout(function () {
			armDrag(current);
		}, DRAG_HOLD_MS);
	});
	document.addEventListener("pointermove", function (event) {
		var current = dragState;
		if (!current || event.pointerId !== current.pointerId) {
			return;
		}
		current.lastX = event.clientX;
		current.lastY = event.clientY;
		if (current.phase === "pending") {
			if (
				Math.abs(event.clientX - current.startX) >
					DRAG_MOVE_TOLERANCE ||
				Math.abs(event.clientY - current.startY) >
					DRAG_MOVE_TOLERANCE
			) {
				cancelPendingDrag();
			}
			return;
		}
		current.tile.style.transform =
			"translate(" +
			(event.clientX - current.armX) +
			"px," +
			(event.clientY - current.armY) +
			"px) scale(1.05)";
		dragRefreshInsertion(current, event.clientX, event.clientY);
		dragAutoScroll(current, event);
	});
	document.addEventListener("pointerup", function (event) {
		var current = dragState;
		if (!current || event.pointerId !== current.pointerId) {
			return;
		}
		if (current.phase === "pending") {
			cancelPendingDrag();
			return;
		}
		event.preventDefault();
		finishDragDrop(current);
	});
	document.addEventListener("pointercancel", function (event) {
		var current = dragState;
		if (!current || event.pointerId !== current.pointerId) {
			return;
		}
		if (current.phase === "pending") {
			cancelPendingDrag();
		} else {
			cancelArmedDrag();
		}
	});
	document.addEventListener("keydown", function (event) {
		if (event.key !== "Escape" || !dragState) {
			return;
		}
		if (dragState.phase === "pending") {
			cancelPendingDrag();
		} else {
			cancelArmedDrag();
		}
	});
	// Once armed, a touchmove must not become a page scroll (the
	// browser otherwise takes the gesture over and fires pointercancel).
	document.addEventListener(
		"touchmove",
		function (event) {
			if (dragState && dragState.phase === "armed") {
				event.preventDefault();
			}
		},
		{ passive: false }
	);

	function sectionActions(group) {
		return state.actions.filter(function (action) {
			return (
				action.group === group &&
				!isHidden(action.name) &&
				!isPinned(action.name) &&
				!isDangerAction(action.name) &&
				!isBrightnessStep(action.name) &&
				!isVolumeSet(action.name) &&
				(state.showAll || !isMenuAction(action.name))
			);
		});
	}

	function dangerActions() {
		var actions = [];
		DANGER_ACTIONS.forEach(function (name) {
			var action = findAction(name);
			if (action && !isHidden(name)) {
				actions.push(action);
			}
		});
		return actions;
	}

	function hasDangerActions() {
		return dangerActions().length > 0;
	}

	// One section per page: a straight tile grid for the group, like the
	// other sections. Dangerous actions get their own Admin section.
	function renderGroupPage(group) {
		// segmentKey null = not draggable (Admin). Otherwise the key is
		// the subgroup heading the tiles sit under ("" for a flat group
		// or the trailing no-subgroup run), so drag stays in-segment.
		function appendTiles(list, segmentKey) {
			list.forEach(function (action) {
				var tile = buildActionTile(action, false, false);
				if (segmentKey !== null && segmentKey !== undefined) {
					tile.setAttribute("data-drag-kind", "group");
					tile.setAttribute("data-drag-group", group);
					tile.setAttribute("data-drag-sub", segmentKey);
				}
				els.grid.appendChild(tile);
			});
		}

		if (group === "Admin") {
			var danger = dangerActions();
			appendTiles(danger, null);
			if (!danger.length) {
				els.grid.appendChild(
					makeNode("p", "empty", "No admin actions here.")
				);
			}
			return;
		}

		var actions = sectionActions(group);

		if (group === "Media") {
			els.grid.appendChild(renderNowCard(state.nowPlaying));
			if (findAction("volume_set")) {
				var volTile = makePlainTile(
					"\uD83D\uDD0A",
					"Volume",
					"Presets and slider",
					"Media",
					function () {
						openVolume();
					}
				);
				volTile.setAttribute("data-action", "@volume");
				els.grid.appendChild(volTile);
			}
		}

		// One Brightness tile replaces the up/down pair.
		if (group === "System") {
			var bright = makePlainTile(
				"\uD83D\uDD06",
				"Brightness",
				"Presets and slider",
				"System",
				function () {
					openBrightness();
				}
			);
			bright.setAttribute("data-action", "@brightness");
			els.grid.appendChild(bright);
		}

		// Shortcut first, so adding an app never needs a scroll.
		if (group === "Apps") {
			var add = makePlainTile(
				"+",
				"Add more apps",
				"Your apps and websites",
				"Apps",
				function () {
					openAppsManager();
				}
			);
			add.setAttribute("data-action", "@add-apps");
			els.grid.appendChild(add);
		}

		var subs = visibleSubgroups(group).filter(function (sub) {
			return sub !== "Receive from Mac";
		});
		if (subs.length > 1) {
			var grouped = {};
			actions.forEach(function (action) {
				var key = action.subgroup || "";
				if (!grouped[key]) {
					grouped[key] = [];
				}
				grouped[key].push(action);
			});
			subs.forEach(function (sub) {
				var list = grouped[sub];
				if (!list || !list.length) {
					return;
				}
				els.grid.appendChild(
					makeNode("div", "group-sub", sub)
				);
				appendTiles(list, sub);
			});
			if (grouped[""] && grouped[""].length) {
				appendTiles(grouped[""], "");
			}
		} else {
			appendTiles(actions, "");
		}

		if (group === "Send to Mac") {
			els.grid.appendChild(
				makeNode("div", "group-sub", "Receive from Mac")
			);
			var receive = makePlainTile(
				"⬇",
				"Receive from Mac",
				"Files sent from your Mac",
				"Send to Mac",
				function () {
					selectPage("@receive");
				}
			);
			receive.setAttribute("data-action", "@receive");
			els.grid.appendChild(receive);
		}
		if (
			!actions.length &&
			group !== "Media" &&
			group !== "Send to Mac" &&
			group !== "Apps" &&
			group !== "System"
		) {
			els.grid.appendChild(
				makeNode(
					"p",
					"empty",
					"No buttons here. Open Settings for more actions, or unhide one in Arrange."
				)
			);
		}
	}

	function pinnedHomeActions() {
		var pinned = [];
		state.layout.pinned.forEach(function (name) {
			var action = findAction(name);
			if (action && !isHidden(name) && pinned.length < 6) {
				pinned.push(action);
			}
		});
		if (!pinned.length) {
			["lock", "ping_mac", "wifi_toggle"].forEach(function (name) {
				var action = findAction(name);
				if (action && !isHidden(name)) {
					pinned.push(action);
				}
			});
		}
		return pinned;
	}

	function renderSearchResults(query) {
		// Search every group, including pinned buttons, but never hidden ones.
		var actions = state.actions.filter(function (action) {
			if (
				isHidden(action.name) ||
				isBrightnessStep(action.name) ||
				isVolumeSet(action.name) ||
				(!isGroupVisible(action.group) && !isPinned(action.name))
			) {
				return false;
			}
			var haystack = [
				action.label,
				action.name,
				action.group,
				action.note || ""
			]
				.join(" ")
				.toLowerCase();
			return haystack.indexOf(query) >= 0;
		});
		els.filterCount.textContent =
			actions.length +
			(actions.length === 1 ? " match" : " matches");
		els.filterCount.hidden = false;
		els.filterClear.hidden = false;
		if (!actions.length) {
			var emptyWrap = makeNode("div", "empty-results");
			emptyWrap.appendChild(
				makeNode(
					"p",
					"empty",
					'No buttons match "' + state.filter.trim() + '".'
				)
			);
			emptyWrap.appendChild(
				pageButton("Clear search", "ghost", function () {
					setFilter("");
					els.filterInput.focus();
				})
			);
			els.grid.appendChild(emptyWrap);
			return;
		}
		actions.forEach(function (action) {
			els.grid.appendChild(
				buildActionTile(action, false, true)
			);
		});
	}

	function renderHomePage() {
		var query = state.filter.trim().toLowerCase();
		if (query) {
			renderSearchResults(query);
			return;
		}
		els.filterCount.hidden = true;
		els.filterClear.hidden = true;

		var pinnedHead = makeNode("div", "section-head");
		pinnedHead.appendChild(
			makeNode("span", "section-title", "Pinned")
		);
		pinnedHead.appendChild(
			pageButton(
				state.view.quick ? "Hide pinned" : "Show pinned",
				"ghost",
				function () {
					setViewFlag("quick", !state.view.quick);
				}
			)
		);
		els.grid.appendChild(pinnedHead);
		if (state.view.quick) {
			pinnedHomeActions().forEach(function (action) {
				var tile = buildActionTile(action, true, false);
				tile.setAttribute("data-drag-kind", "pinned");
				els.grid.appendChild(tile);
			});
		}

		var links = makeNode("div", "clip-actions");
		links.appendChild(
			pageButton("\u2728 Set Mode", "ghost", function () {
				selectPage("@scenes");
			})
		);
		links.appendChild(
			pageButton("🌡️ Mac stats", "ghost", function () {
				selectPage("@system");
			})
		);
		links.appendChild(
			pageButton("\uD83D\uDD14 Ping Mac", "primary", function () {
				var ping = findAction("ping_mac");
				if (ping) {
					runAction(ping, this);
				}
			})
		);
		els.grid.appendChild(links);
	}

	function renderMorePage() {
		els.grid.appendChild(
			pageHero(
				"More",
				"Everything else",
				"Pages, settings, and setup tools.",
				null
			)
		);
		var pages = makeNode("div", "menu-list");
		MENU_PAGES.forEach(function (page) {
			pages.appendChild(
				pageButton(page.icon + " " + page.label, "ghost", function () {
					selectPage(page.id);
				})
			);
		});
		els.grid.appendChild(pages);

		var tools = makeNode("div", "menu-list");
		[
			[
				"Guide",
				function () {
					openGuide();
				}
			],
			[
				"Customize view",
				function () {
					openView();
				}
			],
			[
				"Theme",
				function () {
					openThemePicker();
				}
			],
			[
				"Arrange buttons",
				function () {
					renderLayout();
					els.layoutModal.hidden = false;
				}
			],
			[
				"Your apps",
				function () {
					openAppsManager();
				}
			],
			[
				"Your scripts",
				function () {
					openScriptsManager();
				}
			]
		].forEach(function (entry) {
			tools.appendChild(pageButton(entry[0], "ghost", entry[1]));
		});
		if (state.role === "admin") {
			tools.appendChild(
				pageButton("Devices", "ghost", function () {
					els.devicesModal.hidden = false;
					loadDevices();
				})
			);
		}
		els.grid.appendChild(tools);
	}

	function dayKey(date) {
		return (
			date.getFullYear() +
			"-" +
			String(date.getMonth() + 1).padStart(2, "0") +
			"-" +
			String(date.getDate()).padStart(2, "0")
		);
	}

	function barRow(label, count, max) {
		var row = makeNode("div", "bar-row");
		var head = makeNode("div", "bar-head");
		head.appendChild(makeNode("span", "", label));
		head.appendChild(
			makeNode("span", "bar-count", String(count))
		);
		row.appendChild(head);
		var track = makeNode("div", "stat-bar");
		var fill = makeNode("div", "stat-fill");
		var pct = max > 0 ? Math.round((count / max) * 100) : 0;
		fill.style.width =
			Math.max(0, Math.min(100, pct)) + "%";
		track.appendChild(fill);
		row.appendChild(track);
		return row;
	}

	async function renderStatsPage() {
		clear(els.grid);
		els.grid.appendChild(
			pageHero(
				"Usage",
				"Stats",
				"Counts from the last 100 runs saved on this Mac. Typed text is never stored.",
				[
					pageButton("Refresh", "ghost", function () {
						renderStatsPage();
					})
				]
			)
		);
		var target = state.group;
		try {
			var data = await api("/activity");
			if (state.group !== target) {
				return;
			}
			var entries = Array.isArray(data.activity)
				? data.activity
				: [];
			var ok = entries.filter(function (item) {
				return !!item.ok;
			}).length;
			var pct = entries.length
				? Math.round((ok / entries.length) * 100)
				: 0;
			var cards = makeNode("div", "stat-grid");
			cards.appendChild(
				statCard(
					"Runs",
					String(entries.length),
					"actions and scenes",
					null
				)
			);
			cards.appendChild(
				statCard(
					"Successful",
					entries.length ? pct + "%" : "--",
					ok + " completed",
					entries.length ? pct : null
				)
			);
			els.grid.appendChild(cards);

			var byName = {};
			var byDay = {};
			entries.forEach(function (item) {
				var name = item.name || "Unknown";
				byName[name] = (byName[name] || 0) + 1;
				var key = dayKey(new Date((item.at || 0) * 1000));
				byDay[key] = (byDay[key] || 0) + 1;
			});
			var names = Object.keys(byName)
				.sort(function (a, b) {
					return byName[b] - byName[a];
				})
				.slice(0, 8);
			var top = makeNode("div", "page-card");
			top.appendChild(makeNode("h3", "", "Most used"));
			if (!names.length) {
				top.appendChild(
					makeNode(
						"div",
						"bar-count",
						"Nothing logged yet."
					)
				);
			}
			var nameMax = names.length ? byName[names[0]] : 1;
			names.forEach(function (name) {
				top.appendChild(
					barRow(name, byName[name], nameMax)
				);
			});
			els.grid.appendChild(top);

			var week = makeNode("div", "page-card");
			week.appendChild(makeNode("h3", "", "Last 7 days"));
			var keys = [];
			var base = new Date();
			base.setHours(12, 0, 0, 0);
			for (var i = 6; i >= 0; i--) {
				var day = new Date(base.getTime());
				day.setDate(day.getDate() - i);
				keys.push(dayKey(day));
			}
			var dayMax = Math.max.apply(
				null,
				keys
					.map(function (key) {
						return byDay[key] || 0;
					})
					.concat([1])
			);
			keys.forEach(function (key) {
				var parts = key.split("-");
				var label = new Date(
					Number(parts[0]),
					Number(parts[1]) - 1,
					Number(parts[2]),
					12
				).toLocaleDateString([], { weekday: "short" });
				week.appendChild(
					barRow(label, byDay[key] || 0, dayMax)
				);
			});
			els.grid.appendChild(week);
		} catch (err) {
			if (state.group === target) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Could not load stats: " +
							(err.message || "unknown error")
					)
				);
			}
		}
	}

	function renderScenesPage() {
		clear(els.grid);
		els.grid.appendChild(
			pageHero(
				"One tap",
				"Set Mode",
				"A scene chains buttons already on this Mac into one tap. Every step is checked on the Mac, so the phone cannot send arbitrary commands.",
				[
					pageButton(
						"\u2795 Make a scene",
						"primary",
						function () {
							renderSceneEditor(null);
						}
					)
				]
			)
		);
		if (!state.scenes.length) {
			els.grid.appendChild(
				makeNode(
					"div",
					"page-card",
					"No scenes yet. Make one above."
				)
			);
			return;
		}
		state.scenes.forEach(function (scene) {
			var card = makeNode("button", "scene-card");
			card.type = "button";
			card.setAttribute("data-scene", scene.name);
			card.appendChild(
				makeNode(
					"div",
					"scene-icon",
					scene.icon || "\u2728"
				)
			);
			card.appendChild(
				makeNode("div", "scene-title", scene.label)
			);
			card.appendChild(
				makeNode("div", "scene-note", scene.note || "")
			);
			card.appendChild(
				makeNode(
					"div",
					"scene-steps",
					(scene.steps || []).join(" \u2192 ")
				)
			);
			card.addEventListener("click", function () {
				runScene(scene, card);
			});
			els.grid.appendChild(card);
			if (scene.custom) {
				var row = makeNode("div", "clip-actions");
				row.appendChild(
					pageButton("Edit", "ghost", function () {
						renderSceneEditor(scene);
					})
				);
				row.appendChild(
					pageButton("Delete", "danger", async function () {
						var yes = await openDialog({
							title: "Delete " + scene.label + "?",
							message:
								"Remove this scene from the Mac? This cannot be undone.",
							ok: "Delete",
							danger: true
						});
						if (!yes) {
							return;
						}
						try {
							await api("/scene/delete", {
								method: "POST",
								body: JSON.stringify({ name: scene.name })
							});
							setStatus("ok", "Scene deleted.");
							refreshScenes();
						} catch (err) {
							setStatus(
								"err",
								err.message || "Could not delete scene."
							);
						}
					})
				);
				els.grid.appendChild(row);
			}
		});
	}

	async function refreshScenes() {
		try {
			var data = await api("/actions");
			state.actions = Array.isArray(data.actions)
				? data.actions
				: state.actions;
			state.scenes = Array.isArray(data.scenes)
				? data.scenes
				: [];
			state.role = data.role || state.role;
			if (data.device_status) {
				state.deviceStatus = data.device_status;
			}
			applySpectateUi();
			renderScenesPage();
		} catch (err) {
			setStatus(
				"err",
				err.message || "Could not refresh scenes."
			);
		}
	}

	function renderSceneEditor(existing) {
		clear(els.grid);
		els.grid.appendChild(
			pageHero(
				"Scene builder",
				existing ? "Edit scene" : "Make a scene",
				"Pick up to 8 safe buttons already on this Mac. Text, sleep, restart, shut down, empty trash, and reload are not allowed."
			)
		);
		var form = makeNode("div", "page-card");
		var fields = [
			[
				"Label",
				"sceneLabel",
				existing ? existing.label : "",
				"e.g. Disco time"
			],
			[
				"Name (letters, numbers, - or _)",
				"sceneName",
				existing ? existing.name : "",
				"e.g. disco_time"
			],
			[
				"Icon (emoji)",
				"sceneIcon",
				existing ? existing.icon : "\u2728",
				""
			],
			[
				"Note",
				"sceneNote",
				existing ? existing.note : "",
				"What this scene does"
			]
		];
		var inputs = {};
		fields.forEach(function (field) {
			var label = makeNode("label", "field");
			label.appendChild(makeNode("span", "", field[0]));
			var input = makeNode("input", "edit-input");
			input.id = field[1];
			input.type = "text";
			input.autocomplete = "off";
			input.placeholder = field[3];
			input.value = field[2] || "";
			label.appendChild(input);
			form.appendChild(label);
			inputs[field[1]] = input;
		});
		els.grid.appendChild(form);

		var stepsCard = makeNode("div", "page-card");
		stepsCard.appendChild(
			makeNode("h3", "", "Buttons in this scene")
		);
		var chosen =
			existing && Array.isArray(existing.step_names)
				? existing.step_names.slice()
				: [];
		var chosenList = makeNode("div");
		var hint = makeNode(
			"div",
			"bar-count",
			chosen.length + " of 8 selected"
		);
		function paintChips() {
			clear(chosenList);
			chosen.forEach(function (name) {
				var action = findAction(name);
				var chip = makeNode(
					"button",
					"step-chip on",
					(action ? action.icon + " " : "") +
						(action ? action.label : name)
				);
				chip.type = "button";
				chip.title = "Remove";
				chip.addEventListener("click", function () {
					chosen = chosen.filter(function (item) {
						return item !== name;
					});
					paintChips();
				});
				chosenList.appendChild(chip);
			});
			hint.textContent = chosen.length + " of 8 selected";
		}
		paintChips();
		stepsCard.appendChild(chosenList);
		stepsCard.appendChild(hint);
		stepsCard.appendChild(
			makeNode("h3", "", "Available buttons")
		);
		var available = makeNode("div");
		state.actions.forEach(function (action) {
			if (
				action.input ||
				CUSTOM_SCENE_DENY.indexOf(action.name) >= 0
			) {
				return;
			}
			var chip = makeNode(
				"button",
				"step-chip",
				action.icon + " " + action.label
			);
			chip.type = "button";
			chip.addEventListener("click", function () {
				if (chosen.indexOf(action.name) >= 0) {
					chosen = chosen.filter(function (item) {
						return item !== action.name;
					});
				} else if (chosen.length < 8) {
					chosen.push(action.name);
				} else {
					setStatus(
						"err",
						"A scene can hold up to 8 buttons."
					);
					return;
				}
				paintChips();
			});
			available.appendChild(chip);
		});
		stepsCard.appendChild(available);
		els.grid.appendChild(stepsCard);

		var actions = makeNode("div", "clip-actions");
		actions.appendChild(
			pageButton(
				"Save scene",
				"primary",
				async function () {
					var label = inputs.sceneLabel.value.trim();
					var name = inputs.sceneName.value
						.trim()
						.toLowerCase()
						.replace(/[^a-z0-9_-]+/g, "_");
					if (!label || !name || !chosen.length) {
						setStatus(
							"err",
							"Add a label, a name, and at least one button."
						);
						return;
					}
					try {
						var data = await api("/scene/save", {
							method: "POST",
							body: JSON.stringify({
								name: name,
								label: label,
								icon: inputs.sceneIcon.value.trim(),
								note: inputs.sceneNote.value.trim(),
								steps: chosen
							})
						});
						setStatus("ok", data.message || "Scene saved.");
						refreshScenes();
					} catch (err) {
						setStatus(
							"err",
							err.message || "Could not save scene."
						);
					}
				}
			)
		);
		actions.appendChild(
			pageButton("Cancel", "ghost", function () {
				renderScenesPage();
			})
		);
		els.grid.appendChild(actions);
	}

	async function runScene(scene, card) {
		if (blockedBySpectate()) {
			return;
		}
		if (state.busy) {
			return;
		}
		if (scene.confirm) {
			var ok = await openDialog({
				title: scene.label,
				message:
					scene.confirm_text ||
					scene.note + "\n\nRun this scene on the Mac?",
				ok: scene.confirm_ok || "Run",
				danger: true
			});
			if (!ok) {
				return;
			}
		}
		state.busy = true;
		card.classList.add("busy");
		card.setAttribute("aria-busy", "true");
		setStatus("busy", scene.label + "...");
		try {
			var data = await api(
				"/scene/" + encodeURIComponent(scene.name),
				{
					method: "POST",
					body: "{}"
				}
			);
			setStatus(
				data.ok ? "ok" : "err",
				scene.label + " - " + (data.message || "Done")
			);
			if (!data.ok) {
				var failed = (data.results || []).filter(
					function (item) {
						return !item.ok;
					}
				)[0];
				openDialog({
					title: scene.label,
					message:
						(failed && failed.message) ||
						"The scene stopped early.",
					ok: "OK",
					cancel: false
				});
			}
		} catch (err) {
			if (err.status === 401) {
				forgetToken();
				els.tokenInput.value = "";
				showLock(
					"That token was not accepted. Check the Terminal on your Mac."
				);
				return;
			}
			setStatus("err", err.message || "Failed");
			openDialog({
				title: "Could not run " + scene.label,
				message: err.message || "Failed",
				ok: "OK",
				cancel: false
			});
		} finally {
			state.busy = false;
			card.classList.remove("busy");
			card.removeAttribute("aria-busy");
		}
	}

	// Shared debounced volume_set sender for the playback popup volume
	// bar and the Volume sheet: input events call send() (200ms
	// debounce), release calls flush() for the final value. Latest
	// value always wins while a send is in flight — never dropped,
	// never one request per pixel. Sends go through executeAction.
	function createVolumeSender() {
		var timer = null;
		var inFlight = false;
		var pending = null;
		var lastSent = null;
		var externalDrift = false;
		function pump() {
			if (inFlight || pending === null) {
				return;
			}
			if (pending === lastSent && !externalDrift) {
				pending = null;
				return;
			}
			externalDrift = false;
			if (isSpectate()) {
				pending = null;
				return;
			}
			var action = findAction("volume_set");
			if (!action) {
				pending = null;
				return;
			}
			var value = pending;
			pending = null;
			if (timer) {
				clearTimeout(timer);
				timer = null;
			}
			inFlight = true;
			lastSent = value;
			executeAction(action, String(value), null, {
				quiet: true,
				keepBusy: false
			}).then(function (ok) {
				inFlight = false;
				if (!ok) {
					lastSent = null;
				}
				pump();
			});
		}
		return {
			send: function (value) {
				pending = value;
				if (timer) {
					clearTimeout(timer);
				}
				timer = setTimeout(pump, 200);
			},
			flush: function () {
				if (timer) {
					clearTimeout(timer);
					timer = null;
				}
				pump();
			},
			seed: function (value) {
				lastSent = value;
				pending = null;
				externalDrift = false;
				if (timer) {
					clearTimeout(timer);
					timer = null;
				}
			},
			noteExternal: function (value) {
				if (value !== lastSent) {
					externalDrift = true;
				}
			}
		};
	}

	function currentVolumePercent() {
		var status = state.status || {};
		if (typeof status.volume === "number") {
			return Math.max(0, Math.min(100, status.volume));
		}
		var action = findAction("volume_set");
		var range =
			action && action.input ? action.input.range : null;
		if (range && typeof range.value === "number") {
			return Math.max(0, Math.min(100, range.value));
		}
		return 50;
	}

	// Dedicated Volume sheet (mirrors the Brightness sheet): presets +
	// live slider seeded from the real volume, Mute toggle. Shares the
	// debounced volume_set sender with the playback popup.
	var volumeSender = createVolumeSender();
	var volumeSliderActive = false;
	var volumeSheetPollTimer = null;

	function updateVolumeMuteButton() {
		var action = findAction("volume_mute");
		els.volumeMute.hidden = !action;
		if (!action) {
			return;
		}
		var status = state.status || {};
		var muted = status.muted === true;
		els.volumeMute.textContent = muted
			? "\uD83D\uDD0A Unmute"
			: "\uD83D\uDD07 Mute";
		els.volumeMute.setAttribute(
			"aria-pressed",
			muted ? "true" : "false"
		);
	}

	function refreshVolumeSheetFromStatus() {
		if (els.volumeModal.hidden) {
			return;
		}
		updateVolumeMuteButton();
		var status = state.status || {};
		if (typeof status.volume !== "number") {
			return;
		}
		var value = Math.max(0, Math.min(100, status.volume));
		if (volumeSliderActive) {
			volumeSender.noteExternal(value);
			return;
		}
		els.volumeRange.value = String(value);
		els.volumeValue.textContent = value + "%";
		volumeSender.seed(value);
	}

	function stopVolumeSheetPoll() {
		if (volumeSheetPollTimer) {
			clearInterval(volumeSheetPollTimer);
			volumeSheetPollTimer = null;
		}
	}

	function openVolume() {
		if (!findAction("volume_set")) {
			return;
		}
		var seed = currentVolumePercent();
		els.volumeRange.value = String(seed);
		els.volumeValue.textContent = seed + "%";
		volumeSender.seed(seed);
		updateVolumeMuteButton();
		volumeSliderActive = false;
		els.volumeModal.hidden = false;
		pollStatus();
		stopVolumeSheetPoll();
		volumeSheetPollTimer = setInterval(function () {
			if (els.volumeModal.hidden) {
				stopVolumeSheetPoll();
				return;
			}
			pollStatus();
		}, 2000);
	}

	function closeVolume() {
		stopVolumeSheetPoll();
		volumeSliderActive = false;
		els.volumeModal.hidden = true;
		volumeSender.flush();
	}

	var playerVolumeSender = createVolumeSender();
	var playerVolumeActive = false;
	var playerPlayPauseButton = null;

	function refreshPlayerPlayPauseIcon() {
		if (!playerPlayPauseButton || els.playerModal.hidden) {
			return;
		}
		var now = state.nowPlaying || {};
		playerPlayPauseButton.textContent = now.playing
			? "\u23f8"
			: "\u25b6";
	}

	function refreshPlayerVolumeFromStatus() {
		if (
			els.playerModal.hidden ||
			!els.playerVolumeRow ||
			els.playerVolumeRow.hidden
		) {
			return;
		}
		var status = state.status || {};
		if (typeof status.volume !== "number") {
			return;
		}
		var value = Math.max(0, Math.min(100, status.volume));
		if (playerVolumeActive) {
			playerVolumeSender.noteExternal(value);
			return;
		}
		els.playerVolume.value = String(value);
		els.playerVolumeValue.textContent = value + "%";
		playerVolumeSender.seed(value);
	}

	function openPlayerControls() {
		clear(els.playerList);
		playerPlayPauseButton = null;
		playerVolumeActive = false;
		var now = state.nowPlaying || {};
		[
			["previous_track", "ghost", "\u23ee"],
			["play_pause", "primary", now.playing ? "\u23f8" : "\u25b6"],
			["next_track", "ghost", "\u23ed"]
		].forEach(function (entry) {
			var action = findAction(entry[0]);
			if (!action) {
				return;
			}
			var button = makeNode(
				"button",
				"btn " + entry[1] + " player-btn",
				entry[2]
			);
			button.type = "button";
			button.title = action.label;
			button.setAttribute("aria-label", action.label);
			if (entry[0] === "play_pause") {
				playerPlayPauseButton = button;
			}
			button.addEventListener("click", function () {
				runAction(action, button);
			});
			els.playerList.appendChild(button);
		});
		var volumeAction = findAction("volume_set");
		els.playerVolumeRow.hidden = !volumeAction;
		if (volumeAction) {
			var seed = currentVolumePercent();
			els.playerVolume.value = String(seed);
			els.playerVolumeValue.textContent = seed + "%";
			playerVolumeSender.seed(seed);
		}
		els.playerModal.hidden = false;
		// Refresh the glyph from a fresh poll (the card behind the
		// popup may be showing a state from a few seconds ago).
		pollNowPlaying();
	}

	function closePlayerControls() {
		playerVolumeActive = false;
		els.playerModal.hidden = true;
	}

	function renderNowCard(data) {
		var card = document.createElement("button");
		card.type = "button";
		card.className = "now-card";
		card.id = "nowCard";
		card.setAttribute("aria-label", "Open playback controls");
		card.addEventListener("click", openPlayerControls);
		var playing = data && data.playing;
		card.appendChild(
			makeNode("div", "now-art", playing ? "🎵" : "🎧")
		);
		card.appendChild(
			makeNode(
				"div",
				"now-title",
				playing
					? data.title || "Playing"
					: "Nothing playing"
			)
		);
		card.appendChild(
			makeNode(
				"div",
				"now-artist",
				playing
					? [data.artist, data.album, data.source]
							.filter(Boolean)
							.join(" \u00b7 ")
					: "Open Spotify or Music on the Mac"
			)
		);
		var progress = makeNode("div", "now-progress");
		var current =
			playing && data.duration > 0
				? Math.min(
						100,
						Math.round(
							(data.position / data.duration) * 100
						)
					)
				: 0;
		var elapsed =
			playing && data.position
				? Math.floor(data.position / 60) +
					":" +
					String(data.position % 60).padStart(2, "0")
				: "0:00";
		var total =
			playing && data.duration
				? Math.floor(data.duration / 60) +
					":" +
					String(data.duration % 60).padStart(2, "0")
				: "0:00";
		progress.appendChild(makeNode("span", "", elapsed));
		var track = makeNode("div", "now-track");
		var fill = makeNode("div", "now-fill");
		fill.style.width = current + "%";
		track.appendChild(fill);
		progress.appendChild(track);
		progress.appendChild(makeNode("span", "", total));
		card.appendChild(progress);
		return card;
	}

	var nowBusy = false;
	async function pollNowPlaying() {
		if (nowBusy || !state.token || els.app.hidden) {
			return;
		}
		nowBusy = true;
		try {
			var data = await api("/now-playing");
			state.nowPlaying = data;
			refreshPlayerPlayPauseIcon();
			var old = document.getElementById("nowCard");
			if (old && old.parentNode) {
				old.parentNode.replaceChild(
					renderNowCard(data),
					old
				);
			}
			updateTileStates();
			setNowChip();
		} catch (err) {
			// The status strip already shows connection problems; stay quiet here.
		} finally {
			nowBusy = false;
		}
	}

	async function renderSoundPage() {
		clear(els.grid);
		var buttons = [];
		var volume = findAction("volume_set");
		var nextOutput = findAction("audio_output_next");
		if (volume) {
			buttons.push(
				pageButton("Set volume", "primary", function () {
					openVolume();
				})
			);
		}
		if (nextOutput) {
			buttons.push(
				pageButton("Next output", "ghost", function () {
					runAction(nextOutput, this);
				})
			);
		}
		els.grid.appendChild(
			pageHero(
				"Audio",
				"Sound",
				"Pick an output by name. SwitchAudioSource (brew install switchaudio-osx) is needed for this page.",
				buttons
			)
		);
		var target = state.group;
		try {
			var data = await api("/audio-outputs");
			if (state.group !== target) {
				return;
			}
			state.outputs = Array.isArray(data.outputs)
				? data.outputs
				: [];
			state.currentOutput = data.current || "";
			if (!state.outputs.length) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"No audio outputs were found. Install switchaudio-osx on the Mac, then reload this page."
					)
				);
				return;
			}
			state.outputs.forEach(function (name) {
				var row = makeNode(
					"button",
					"output-row" +
						(name === state.currentOutput
							? " current"
							: ""),
					""
				);
				row.type = "button";
				row.appendChild(
					makeNode(
						"span",
						"output-icon",
						name === state.currentOutput ? "\u2713" : "\u{1f50a}"
					)
				);
				row.appendChild(makeNode("span", "output-name", name));
				row.appendChild(
					makeNode(
						"span",
						"output-meta",
						name === state.currentOutput
							? "Current output"
							: "Tap to switch"
					)
				);
				row.addEventListener("click", function () {
					selectAudioOutput(name, row);
				});
				els.grid.appendChild(row);
			});
		} catch (err) {
			if (state.group === target) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Could not read audio outputs: " +
							(err.message || "unknown error")
					)
				);
			}
		}
	}

	async function selectAudioOutput(name, row) {
		if (state.busy) {
			return;
		}
		state.busy = true;
		row.classList.add("busy");
		setStatus("busy", "Switching output...");
		try {
			var data = await api("/action/audio_output_select", {
				method: "POST",
				body: JSON.stringify({ text: name })
			});
			setStatus(
				data.ok ? "ok" : "err",
				data.message || "Output switch"
			);
			if (data.ok) {
				state.currentOutput = name;
				renderSoundPage();
			} else {
				openDialog({
					title: "Could not switch output",
					message: data.message || "Failed",
					ok: "OK",
					cancel: false
				});
			}
		} catch (err) {
			setStatus("err", err.message || "Failed");
			openDialog({
				title: "Could not switch output",
				message: err.message || "Failed",
				ok: "OK",
				cancel: false
			});
		} finally {
			state.busy = false;
			row.classList.remove("busy");
		}
	}

	function renderFindPage() {
		clear(els.grid);
		var ping = findAction("ping_mac");
		var note = findAction("notify_mac");
		var buttons = [];
		if (note) {
			buttons.push(
				pageButton("Write a note", "ghost", function () {
					runAction(note, this);
				})
			);
		}
		els.grid.appendChild(
			pageHero(
				"Locate",
				"Find my Mac",
				"Plays a short sound and pops a notification on the Mac. Nothing is unlocked or changed.",
				buttons
			)
		);
		if (ping) {
			var big = makeNode(
				"button",
				"find-button",
				"🔔  Ping my Mac"
			);
			big.type = "button";
			big.setAttribute("aria-label", "Ping my Mac");
			big.addEventListener("click", function () {
				runAction(ping, big);
			});
			els.grid.appendChild(big);
		} else {
			els.grid.appendChild(
				makeNode(
					"div",
					"page-card",
					"The ping action is not available on this server."
				)
			);
		}
		var card = makeNode("div", "guide-card");
		card.appendChild(makeNode("h3", "", "Good to know"));
		var list = makeNode("ul");
		[
			"The sound repeats three times. If volume is muted, the notification still appears.",
			"Write a note sends a short message to the Mac screen.",
			"MacSide must still be running on the Mac and on the same Wi-Fi."
		].forEach(function (text) {
			list.appendChild(makeNode("li", "", text));
		});
		card.appendChild(list);
		els.grid.appendChild(card);
	}

	function fmtBytes(value) {
		if (!value || value < 0) {
			return "Unknown";
		}
		if (value >= 1073741824) {
			return (value / 1073741824).toFixed(1) + " GB";
		}
		return Math.round(value / 1048576) + " MB";
	}

	function fmtUptime(seconds) {
		if (
			seconds === null ||
			seconds === undefined ||
			seconds < 0
		) {
			return "Unknown";
		}
		var minutes = Math.floor(seconds / 60);
		var days = Math.floor(minutes / 1440);
		var hours = Math.floor((minutes % 1440) / 60);
		if (days) {
			return days + "d " + hours + "h";
		}
		var mins = minutes % 60;
		return hours ? hours + "h " + mins + "m" : mins + "m";
	}

	function statCard(label, value, detail, percent) {
		var card = makeNode("div", "stat-card");
		card.appendChild(makeNode("div", "stat-label", label));
		card.appendChild(makeNode("div", "stat-value", value));
		if (detail) {
			card.appendChild(
				makeNode("div", "stat-detail", detail)
			);
		}
		if (typeof percent === "number") {
			var bar = makeNode("div", "stat-bar");
			var fill = makeNode("div", "stat-fill");
			fill.style.width =
				Math.max(0, Math.min(100, percent)) + "%";
			bar.appendChild(fill);
			card.appendChild(bar);
		}
		return card;
	}

	function infoRow(label, value) {
		var row = makeNode("div", "info-row");
		row.appendChild(makeNode("span", "info-label", label));
		row.appendChild(
			makeNode("span", "info-value", value || "Unknown")
		);
		return row;
	}

	function stopSystemTimer() {
		if (state.systemTimer) {
			clearInterval(state.systemTimer);
			state.systemTimer = null;
		}
	}

	// Live hardware dashboard: CPU/RAM/disk/uptime plus SMC temperatures
	// and fans. Polls /system-info every 5 s while this page is open
	// (renderGrid stops the timer on any navigation; a failed tick keeps
	// the last good numbers instead of blanking the page).
	async function renderSystemPage() {
		stopSystemTimer();
		clear(els.grid);
		els.grid.appendChild(
			pageHero(
				"Live",
				"Mac stats",
				"CPU, memory, temperatures, disk and fans — refreshing live while this page is open.",
				[
					pageButton("Refresh", "ghost", function () {
						renderSystemPage();
					})
				]
			)
		);
		var target = state.group;
		var body = makeNode("div");
		els.grid.appendChild(body);
		var busy = false;

		function tempText(value) {
			return typeof value === "number"
				? Math.round(value) + "°C"
				: "--";
		}

		function fill(info) {
			clear(body);
			var load = Array.isArray(info.cpu_load)
				? info.cpu_load.join(" / ")
				: "";
			var grid = makeNode("div", "stat-grid");
			grid.appendChild(
				statCard(
					"CPU",
					(info.cpu_percent || 0) + "%",
					(info.cpu_cores || 0) + " cores, load " + load,
					info.cpu_percent
				)
			);
			grid.appendChild(
				statCard(
					"CPU temp",
					tempText(info.cpu_temp_c),
					info.cpu_temp_c == null
						? "No sensor reading"
						: "processor average",
					null
				)
			);
			grid.appendChild(
				statCard(
					"GPU temp",
					tempText(info.gpu_temp_c),
					info.gpu_temp_c == null
						? "No sensor reading"
						: "graphics average",
					null
				)
			);
			grid.appendChild(
				statCard(
					"Memory",
					fmtBytes(info.memory_used),
					"of " + fmtBytes(info.memory_total),
					info.memory_percent
				)
			);
			grid.appendChild(
				statCard(
					"Disk free",
					fmtBytes(info.disk_free),
					"of " + fmtBytes(info.disk_total),
					info.disk_percent
				)
			);
			grid.appendChild(
				statCard(
					"Uptime",
					fmtUptime(info.uptime_seconds),
					"since last boot",
					null
				)
			);
			if (
				Array.isArray(info.fans_rpm) &&
				info.fans_rpm.length
			) {
				grid.appendChild(
					statCard(
						"Fan",
						Math.round(info.fans_rpm[0]) + " RPM",
						info.fans_rpm.length > 1
							? info.fans_rpm.length + " fans"
							: "fan speed",
						null
					)
				);
			}
			body.appendChild(grid);

			var details = makeNode("div", "page-card");
			details.appendChild(infoRow("macOS", info.macos));
			details.appendChild(
				infoRow("Computer", info.computer)
			);
			details.appendChild(
				infoRow("LAN address", info.lan_ip)
			);
			details.appendChild(
				infoRow("Audio output", info.audio_output)
			);
			details.appendChild(
				infoRow(
					"Battery",
					typeof info.battery === "number"
						? info.battery +
								"%" +
								(info.charging ? " (charging)" : "")
						: "No battery"
				)
			);
			details.appendChild(
				infoRow("Wired memory", fmtBytes(info.memory_wired))
			);
			details.appendChild(
				infoRow(
					"Compressed memory",
					fmtBytes(info.memory_compressed)
				)
			);
			details.appendChild(
				infoRow("Free memory", fmtBytes(info.memory_free))
			);
			details.appendChild(
				infoRow(
					"Swap used",
					(info.memory_swap_used
						? fmtBytes(info.memory_swap_used)
						: "0 MB") +
						(info.memory_swap_total
							? " of " +
								fmtBytes(info.memory_swap_total)
							: "")
				)
			);
			body.appendChild(details);
		}

		async function refresh() {
			if (
				busy ||
				state.group !== target ||
				els.app.hidden ||
				document.visibilityState === "hidden"
			) {
				return;
			}
			busy = true;
			try {
				var info = await api("/system-info");
				if (state.group !== target) {
					return;
				}
				state.systemInfo = info;
				fill(info);
			} catch (err) {
				if (state.group === target && !body.firstChild) {
					body.appendChild(
						makeNode(
							"div",
							"page-card",
							"Could not read system info: " +
								(err.message || "unknown error")
						)
					);
				}
			} finally {
				busy = false;
			}
		}

		await refresh();
		if (state.group === target && !els.app.hidden) {
			state.systemTimer = setInterval(refresh, 5000);
		}
	}

	function formatTransferBytes(bytes) {
		var n = Number(bytes);
		if (!isFinite(n) || n < 0) {
			return "";
		}
		if (n >= 1048576) {
			return (n / 1048576).toFixed(1) + " MB";
		}
		if (n >= 1024) {
			return (n / 1024).toFixed(1) + " KB";
		}
		return n + " B";
	}

	async function renderReceiveFromMac() {
		var targetGroup = state.group;
		var targetSubgroup = state.subgroup;
		clear(els.grid);

		var card = makeNode("div", "page-card receive-card");
		card.style.setProperty("--accent", groupColor("Send to Mac"));
		var title = makeNode("div", "receive-title", "Receive from Mac");
		var body = makeNode("div", "receive-body");
		var actions = makeNode("div", "receive-actions");
		card.appendChild(title);
		card.appendChild(body);
		card.appendChild(actions);
		els.grid.appendChild(card);

		function stale() {
			return (
				state.group !== targetGroup ||
				state.subgroup !== targetSubgroup
			);
		}

		function renderWaiting() {
			body.textContent = "Waiting for a file from your Mac...";
			clear(actions);
			var note = makeNode(
				"p",
				"receive-note",
				"Files/folders up to 10 MB. For larger files, use AirDrop (Mac/iPhone) or LocalSend (Android/Windows/Linux)."
			);
			actions.appendChild(note);
		}

		function renderTransfer(transfer) {
			clear(body);
			clear(actions);
			var name = makeNode(
				"div",
				"receive-name",
				transfer.name || "File"
			);
			var meta = makeNode("div", "receive-meta");
			var kind =
				transfer.kind === "folder" ? "Folder" : "File";
			var size = formatTransferBytes(transfer.size);
			meta.textContent = size ? kind + " \u00b7 " + size : kind;
			body.appendChild(name);
			body.appendChild(meta);

			var downloadBtn = pageButton(
				"Download",
				"primary receive-download",
				async function () {
					if (downloadBtn.disabled) {
						return;
					}
					downloadBtn.disabled = true;
					clearBtn.disabled = true;
					state.receiveBusy = true;
					setStatus("busy", "Downloading...");
					try {
						var response = await fetch(
							"/transfer/download/" +
								encodeURIComponent(transfer.token),
							{
								headers: await authHeaders(),
								cache: "no-store"
							}
						);
						if (!response.ok) {
							var errData = await response
								.json()
								.catch(function () {
									return null;
								});
							throw new Error(
								(errData && errData.message) ||
									"Download failed."
							);
						}
						var blob = await response.blob();
						var filename =
							transfer.name || "download";
						var file = new File([blob], filename, {
							type:
								blob.type ||
								"application/octet-stream"
						});
						var shared = false;
						if (
							navigator.canShare &&
							navigator.share
						) {
							try {
								if (
									navigator.canShare({
										files: [file]
									})
								) {
									await navigator.share({
										files: [file],
										title: filename
									});
									shared = true;
								}
							} catch (shareErr) {
								if (
									shareErr &&
									shareErr.name === "AbortError"
								) {
									shared = true;
								}
							}
						}
						if (!shared) {
							var url = URL.createObjectURL(blob);
							var a = document.createElement("a");
							a.href = url;
							a.download = filename;
							a.rel = "noopener";
							document.body.appendChild(a);
							a.click();
							a.remove();
							setTimeout(function () {
								URL.revokeObjectURL(url);
							}, 60000);
						}
						setStatus("ok", "Downloaded.");
						await refreshReceiveTransfer();
					} catch (err) {
						if (!stale()) {
							setStatus(
								"err",
								err.message || "Download failed."
							);
						}
					} finally {
						state.receiveBusy = false;
						if (!stale()) {
							downloadBtn.disabled = false;
							clearBtn.disabled = false;
						}
					}
				}
			);

			var clearBtn = pageButton(
				"Clear",
				"ghost receive-clear",
				async function () {
					if (clearBtn.disabled) {
						return;
					}
					clearBtn.disabled = true;
					downloadBtn.disabled = true;
					state.receiveBusy = true;
					try {
						await api("/transfer/clear", {
							method: "POST",
							body: "{}"
						});
						setStatus("ok", "Transfer cleared.");
						await refreshReceiveTransfer();
					} catch (err) {
						if (!stale()) {
							setStatus(
								"err",
								err.message || "Could not clear."
							);
						}
					} finally {
						state.receiveBusy = false;
						if (!stale()) {
							clearBtn.disabled = false;
							downloadBtn.disabled = false;
						}
					}
				}
			);

			actions.appendChild(downloadBtn);
			actions.appendChild(clearBtn);
		}

		async function refreshReceiveTransfer() {
			try {
				var data = await api("/transfer");
				if (stale()) {
					return;
				}
				var transfer =
					data && data.transfer ? data.transfer : null;
				if (state.status) {
					state.status.transfer = transfer;
				}
				if (transfer) {
					renderTransfer(transfer);
				} else {
					renderWaiting();
				}
			} catch (err) {
				if (stale()) {
					return;
				}
				clear(body);
				clear(actions);
				body.textContent =
					"Could not check for transfers.";
				var retry = pageButton("Retry", "ghost", function () {
					refreshReceiveTransfer();
				});
				actions.appendChild(retry);
			}
		}

		var current =
			state.status && state.status.transfer
				? state.status.transfer
				: null;
		if (current) {
			renderTransfer(current);
		} else {
			renderWaiting();
		}
		refreshReceiveTransfer();
	}

	async function renderClipboardPage() {
		clear(els.grid);
		var buttons = [];
		var show = findAction("clipboard_get");
		if (show) {
			buttons.push(
				pageButton(
					"Show Mac clipboard",
					"ghost",
					function () {
						runAction(show, this);
					}
				)
			);
		}
		if (state.role === "admin") {
			buttons.push(
				pageButton(
					"Clear list",
					"danger",
					async function () {
						var ok = await openDialog({
							title: "Clear clip list?",
							message:
								"Remove every saved clip from this Mac? This cannot be undone.",
							ok: "Clear",
							danger: true
						});
						if (!ok) {
							return;
						}
						try {
							await api("/clipboard/clear", {
								method: "POST",
								body: "{}"
							});
							renderClipboardPage();
							setStatus("ok", "Clip list cleared.");
						} catch (err) {
							setStatus(
								"err",
								err.message || "Could not clear clips."
							);
						}
					}
				)
			);
		}
		els.grid.appendChild(
			pageHero(
				"Saved on the Mac",
				"Clipboard list",
				"Keep short notes here and copy them back with one tap. Stored privately on the Mac; do not save passwords or codes.",
				buttons
			)
		);

		var composer = makeNode("div", "page-card");
		var textarea = makeNode("textarea", "clip-composer");
		textarea.id = "clipComposer";
		textarea.placeholder =
			"Type or paste text to keep here";
		textarea.setAttribute("aria-label", "Text to save");
		composer.appendChild(textarea);
		var saveButton = pageButton(
			"Save text",
			"primary",
			async function () {
				var text = textarea.value.trim();
				if (!text) {
					setStatus("err", "Type something first.");
					return;
				}
				saveButton.disabled = true;
				try {
					var data = await api("/clipboard", {
						method: "POST",
						body: JSON.stringify({ text: text })
					});
					setStatus(
						data.ok ? "ok" : "err",
						data.message || "Clip saved."
					);
					textarea.value = "";
					renderClipboardPage();
				} catch (err) {
					setStatus(
						"err",
						err.message || "Could not save clip."
					);
				} finally {
					saveButton.disabled = false;
				}
			}
		);
		var composerActions = makeNode("div", "clip-actions");
		composerActions.appendChild(saveButton);
		composer.appendChild(composerActions);
		els.grid.appendChild(composer);

		var target = state.group;
		try {
			var data = await api("/clipboard");
			if (state.group !== target) {
				return;
			}
			state.clips = Array.isArray(data.clips)
				? data.clips
				: [];
			if (!state.clips.length) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"No clips yet. Save some text above."
					)
				);
				return;
			}
			state.clips.forEach(function (item) {
				var card = makeNode("div", "page-card clip-row");
				card.appendChild(
					makeNode("div", "history-icon", "📋")
				);
				var body = makeNode("div", "clip-body");
				body.appendChild(
					makeNode("div", "clip-text", item.text || "")
				);
				body.appendChild(
					makeNode(
						"div",
						"history-meta",
						new Date((item.at || 0) * 1000).toLocaleString()
					)
				);
				var actions = makeNode("div", "clip-actions");
				actions.appendChild(
					pageButton(
						"Copy to Mac",
						"primary",
						async function () {
							if (state.busy) {
								return;
							}
							state.busy = true;
							try {
								var result = await api(
									"/action/clipboard_set",
									{
										method: "POST",
										body: JSON.stringify({
											text: item.text || ""
										})
									}
								);
								setStatus(
									result.ok ? "ok" : "err",
									result.message || "Clipboard updated."
								);
							} catch (err) {
								setStatus(
									"err",
									err.message || "Could not copy clip."
								);
							} finally {
								state.busy = false;
							}
						}
					)
				);
				actions.appendChild(
					pageButton("Delete", "ghost", async function () {
						try {
							var result = await api("/clipboard/delete", {
								method: "POST",
								body: JSON.stringify({ id: item.id })
							});
							setStatus(
								"ok",
								result.message || "Clip deleted."
							);
							renderClipboardPage();
						} catch (err) {
							setStatus(
								"err",
								err.message || "Could not delete clip."
							);
						}
					})
				);
				body.appendChild(actions);
				card.appendChild(body);
				els.grid.appendChild(card);
			});
		} catch (err) {
			if (state.group === target) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Could not load clips: " +
							(err.message || "unknown error")
					)
				);
			}
		}
	}

	async function renderBackupPage() {
		clear(els.grid);
		els.grid.appendChild(
			pageHero(
				"Safe copy",
				"Backup & restore",
				"Your buttons, scenes, clips, and scripts are saved on this Mac every time they change.",
				[
					pageButton("Refresh", "ghost", function () {
						renderBackupPage();
					})
				]
			)
		);
		var target = state.group;
		try {
			var data = await api("/backup");
			if (state.group !== target) {
				return;
			}
			var backup = data.backup || {};
			var scripts = Array.isArray(backup.scripts)
				? backup.scripts.length
				: 0;
			var apps =
				backup.custom_apps &&
				typeof backup.custom_apps === "object"
					? Object.keys(backup.custom_apps).length
					: 0;
			var scenes = Array.isArray(backup.custom_scenes)
				? backup.custom_scenes.length
				: 0;
			var clips = Array.isArray(backup.clips)
				? backup.clips.length
				: 0;

			var info = makeNode("div", "page-card");
			info.appendChild(
				makeNode("h3", "", "Automatic backup on this Mac")
			);
			var saved = data.auto_at
				? new Date(data.auto_at * 1000).toLocaleString()
				: "Not saved yet";
			info.appendChild(backupLine("Last saved", saved));
			info.appendChild(
				backupLine(
					"Saved buttons",
					scripts + " scripts, " + apps + " apps"
				)
			);
			info.appendChild(
				backupLine(
					"Saved extras",
					scenes + " scenes, " + clips + " clips"
				)
			);
			var snaps = Array.isArray(data.snapshots)
				? data.snapshots
				: [];
			info.appendChild(
				backupLine(
					"Older copies",
					snaps.length +
						" saved" +
						(snaps.length === 1 ? "" : "s")
				)
			);
			info.appendChild(
				makeNode(
					"div",
					"bar-count",
					"Stored privately in ~/.macside/. App updates never touch it."
				)
			);
			els.grid.appendChild(info);

			var tools = makeNode("div", "page-card");
			tools.appendChild(makeNode("h3", "", "Keep a copy"));
			var note = makeNode("div", "bar-count");
			note.textContent =
				"Download a file you can keep somewhere safe.";
			tools.appendChild(note);
			var download = makeNode("div", "clip-actions");
			download.appendChild(
				pageButton(
					"Download backup",
					"primary",
					async function () {
						try {
							var fresh = await api("/backup");
							var blob = new Blob(
								[JSON.stringify(fresh.backup, null, 2)],
								{
									type: "application/json"
								}
							);
							var url = URL.createObjectURL(blob);
							var link = document.createElement("a");
							link.href = url;
							link.download =
								"macside-backup-" +
								new Date().toISOString().slice(0, 10) +
								".json";
							document.body.appendChild(link);
							link.click();
							document.body.removeChild(link);
							URL.revokeObjectURL(url);
							setStatus("ok", "Backup downloaded.");
						} catch (err) {
							setStatus(
								"err",
								err.message || "Could not download backup."
							);
						}
					}
				)
			);
			tools.appendChild(download);
			tools.appendChild(
				makeNode("h3", "", "Bring it back")
			);
			tools.appendChild(
				makeNode(
					"div",
					"bar-count",
					"Restoring replaces these lists on the Mac. Your token, approved devices, and history are not changed."
				)
			);
			var restore = makeNode("div", "clip-actions");
			if (state.role === "admin") {
				restore.appendChild(
					pageButton(
						"Restore auto backup",
						"ghost",
						async function () {
							await restoreBackup(
								{ source: "auto" },
								"Restore the automatic backup?"
							);
						}
					)
				);
				var fileInput = makeNode("input", "hidden-file");
				fileInput.type = "file";
				fileInput.accept = ".json,application/json";
				fileInput.setAttribute(
					"aria-label",
					"Backup file to import"
				);
				fileInput.addEventListener(
					"change",
					async function () {
						var file =
							fileInput.files && fileInput.files[0];
						if (!file) {
							return;
						}
						try {
							var text = await file.text();
							var parsed = JSON.parse(text);
							await restoreBackup(
								{ backup: parsed },
								'Import "' +
									file.name +
									'" and replace your saved items?'
							);
						} catch (err) {
							setStatus(
								"err",
								err.status
									? err.message || "Could not import file."
									: "That file is not valid JSON."
							);
						} finally {
							fileInput.value = "";
						}
					}
				);
				tools.appendChild(fileInput);
				restore.appendChild(
					pageButton("Import file", "primary", function () {
						fileInput.click();
					})
				);
			} else {
				restore.appendChild(
					makeNode(
						"div",
						"bar-count",
						"Use the master-token device to restore."
					)
				);
			}
			tools.appendChild(restore);
			els.grid.appendChild(tools);

			if (state.role === "admin" && snaps.length) {
				var history = makeNode("div", "page-card");
				history.appendChild(
					makeNode("h3", "", "Earlier copies")
				);
				history.appendChild(
					makeNode(
						"div",
						"bar-count",
						"Pick the moment just before you deleted something."
					)
				);
				snaps.forEach(function (snap) {
					var row = makeNode("div", "backup-line");
					row.appendChild(
						makeNode(
							"span",
							"",
							new Date(snap.at * 1000).toLocaleString()
						)
					);
					row.appendChild(
						pageButton("Restore", "ghost", function () {
							restoreBackup(
								{ source: "history", name: snap.name },
								"Restore the copy from " +
									new Date(
										snap.at * 1000
									).toLocaleString() +
									"?"
							);
						})
					);
					history.appendChild(row);
				});
				els.grid.appendChild(history);
			}
		} catch (err) {
			if (state.group === target) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Could not load backup info: " +
							(err.message || "unknown error")
					)
				);
			}
		}
	}

	function backupLine(label, value) {
		var line = makeNode("div", "backup-line");
		line.appendChild(makeNode("span", "", label));
		line.appendChild(makeNode("span", "", value || "--"));
		return line;
	}

	async function restoreBackup(payload, message) {
		var yes = await openDialog({
			title: "Restore backup?",
			message:
				message +
				"\n\nAny changes made since that backup will be replaced.",
			ok: "Restore",
			danger: true
		});
		if (!yes) {
			return;
		}
		try {
			var data = await api("/backup/restore", {
				method: "POST",
				body: JSON.stringify(payload)
			});
			setStatus("ok", data.message || "Backup restored.");
			await loadActions();
		} catch (err) {
			setStatus(
				"err",
				err.message || "Could not restore backup."
			);
		}
	}

	async function renderHistoryPage() {
		clear(els.grid);
		var buttons = [];
		if (state.role === "admin") {
			buttons.push(
				pageButton(
					"Clear history",
					"danger",
					async function () {
						var ok = await openDialog({
							title: "Clear history?",
							message:
								"Remove all recent activity from this Mac? This cannot be undone.",
							ok: "Clear",
							danger: true
						});
						if (!ok) {
							return;
						}
						try {
							await api("/activity/clear", {
								method: "POST",
								body: "{}"
							});
							renderHistoryPage();
							setStatus("ok", "Activity history cleared.");
						} catch (err) {
							setStatus(
								"err",
								err.message || "Could not clear history."
							);
						}
					}
				)
			);
		}
		els.grid.appendChild(
			pageHero(
				"Recent",
				"Activity history",
				"The last 100 button and scene runs, with the approved device name. Text you typed is never saved."
			)
		);
		var target = state.group;
		try {
			var data = await api("/activity");
			if (state.group !== target) {
				return;
			}
			var entries = Array.isArray(data.activity)
				? data.activity
				: [];
			if (!entries.length) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Nothing here yet. Tap a button or run a scene to see it logged."
					)
				);
				return;
			}
			entries
				.slice()
				.reverse()
				.forEach(function (entry) {
					var row = makeNode(
						"div",
						"history-row " + (entry.ok ? "ok" : "err")
					);
					row.appendChild(
						makeNode(
							"div",
							"history-icon",
							entry.ok ? "\u2713" : "!"
						)
					);
					var main = makeNode("div");
					main.appendChild(
						makeNode(
							"div",
							"history-name",
							entry.name || "Action"
						)
					);
					var when = new Date(
						(entry.at || 0) * 1000
					).toLocaleString();
					main.appendChild(
						makeNode("div", "history-meta", when)
					);
					row.appendChild(main);
					row.appendChild(
						makeNode(
							"div",
							"history-meta",
							entry.device || "Unknown"
						)
					);
					els.grid.appendChild(row);
				});
		} catch (err) {
			if (state.group === target) {
				els.grid.appendChild(
					makeNode(
						"div",
						"page-card",
						"Could not load history: " +
							(err.message || "unknown error")
					)
				);
			}
		}
	}

	function renderGuideInto(container) {
		clear(container);
		container.appendChild(
			pageHero(
				"Start here",
				"MacSide guide",
				"A plain-language checklist for setting up and using the panel.",
				[
					pageButton(
						"🔔  Ping my Mac",
						"primary",
						function () {
							var ping = findAction("ping_mac");
							if (ping) {
								runAction(ping, this);
							}
						}
					)
				]
			)
		);

		function card(title, bodyNode) {
			var item = makeNode("div", "guide-card");
			item.appendChild(makeNode("h3", "", title));
			item.appendChild(bodyNode);
			container.appendChild(item);
			return item;
		}

		var steps = makeNode("ol");
		[
			"Download MacSide.zip on the Mac and open the MacSide folder.",
			"Double-click MacSide.app. If macOS warns, control-click it and choose Open.",
			"A terminal opens with a web address and QR code. Keep this window open.",
			"On the phone, scan the QR code or open the printed address.",
			"Type a device name, tap Request access, then approve it on the Mac with the Settings button."
		].forEach(function (text) {
			steps.appendChild(makeNode("li", "", text));
		});
		card("First-time setup", steps);

		var noRex = makeNode("div");
		noRex.appendChild(
			makeNode(
				"p",
				"",
				"Rex is not required. MacSide prefers Rex when installed. Otherwise it opens the first available terminal: Ghostty, kitty, iTerm, then Terminal.app."
			)
		);
		var fallback = document.createElement("details");
		fallback.appendChild(
			makeNode(
				"summary",
				"",
				"What if the phone cannot connect?"
			)
		);
		var list = makeNode("ol");
		[
			"Make sure the phone and Mac are on the same Wi-Fi or LAN.",
			"Check that the terminal with MacSide is still open.",
			"Use the exact address from that terminal. A new IP, port, or QR means rescanning.",
			"Approve the device on the Mac, then reload the phone page.",
			"If the Mac has a firewall, allow local network connections for the terminal app."
		].forEach(function (text) {
			list.appendChild(makeNode("li", "", text));
		});
		fallback.appendChild(list);
		noRex.appendChild(fallback);
		card("No Rex? Already handled", noRex);

		var safety = makeNode("div");
		safety.appendChild(
			makeNode(
				"p",
				"",
				"Only approved phones can connect. Buttons are fixed on the Mac; the phone never gets a shell. Approved phones can add scripts that run as your macOS user, so approve only devices you trust."
			)
		);
		card("Safety", safety);

		var tips = makeNode("div");
		var tipList = makeNode("ol");
		[
			"Use the big buttons at the top for Lock, Wi-Fi, Bluetooth, and Sleep.",
			"Tap i on any tile for notes, favorites, and hiding.",
			"Use More for Scenes, Backup, and the other panels. Settings holds rare actions, devices, apps, scripts, and themes. The Help button opens this popup.",
			"Send note is a normal notification; Force note shows a dialog even during Do Not Disturb.",
			"Hold any button, then drag to move it. Use Settings > Arrange buttons to pin any buttons to Home or reorder with the arrows; there is no pin limit.",
			"Use Settings > Customize view on each phone to show only pinned buttons and status, hide groups like Apps, System, and Media, or turn button descriptions on or off. Tap a status chip at the top to open its sheet (volume, battery, playback, system stats).",
			"Home shows the clock and quick buttons. Scenes can be built on the phone; Stats shows your most-used buttons. Backup keeps a private copy on the Mac after every change and can restore a deleted item.",
			"Add a shortcut: iPhone Safari Share > Add to Home Screen, or Android Chrome menu > Install app. It opens full-screen and keeps you signed in."
		].forEach(function (text) {
			tipList.appendChild(makeNode("li", "", text));
		});
		tips.appendChild(tipList);
		card("Everyday tips", tips);
	}

	function renderQuick() {
		clear(els.quick);
		var items = [];
		state.layout.pinned.forEach(function (name) {
			for (var i = 0; i < state.actions.length; i++) {
				if (
					state.actions[i].name === name &&
					!isHidden(name)
				) {
					items.push(state.actions[i]);
					break;
				}
			}
		});
		els.quick.classList.toggle("minimal", state.view.minimal);
		els.quick.hidden = !state.view.minimal || !items.length;
		items.forEach(function (action) {
			var button = document.createElement("button");
			button.type = "button";
			button.className = "quick-btn";
			button.setAttribute("data-action", action.name);
			button.title = action.label;
			button.setAttribute("aria-label", action.label);
			var icon = document.createElement("span");
			icon.className = "ico";
			icon.setAttribute("aria-hidden", "true");
			icon.textContent = action.icon || "\u2022";
			var label = document.createElement("span");
			label.textContent =
				QUICK_LABELS[action.name] || action.label;
			button.appendChild(icon);
			button.appendChild(label);
			button.appendChild(makeInfoBadge(action));
			button.addEventListener("click", function () {
				runAction(action, button);
			});
			els.quick.appendChild(button);
		});
	}

	// Section tabs: one per button group, plus Admin for the dangerous
	// actions. Shown on Home and on group pages.
	function renderTabs() {
		clear(els.tabs);
		visibleActionGroups().forEach(function (group) {
			var tab = document.createElement("button");
			tab.type = "button";
			tab.className =
				"tab" + (group === state.group ? " active" : "");
			tab.textContent = group;
			tab.style.setProperty("--accent", groupColor(group));
			tab.setAttribute("role", "tab");
			tab.setAttribute(
				"aria-selected",
				group === state.group ? "true" : "false"
			);
			tab.addEventListener("click", function () {
				selectPage(group);
			});
			els.tabs.appendChild(tab);
		});
		if (hasDangerActions()) {
			var adminTab = document.createElement("button");
			adminTab.type = "button";
			adminTab.className =
				"tab" + (state.group === "Admin" ? " active" : "");
			adminTab.textContent = "Admin";
			adminTab.style.setProperty(
				"--accent",
				groupColor("Admin")
			);
			adminTab.setAttribute("role", "tab");
			adminTab.setAttribute(
				"aria-selected",
				state.group === "Admin" ? "true" : "false"
			);
			adminTab.addEventListener("click", function () {
				selectPage("Admin");
			});
			els.tabs.appendChild(adminTab);
		}
		scrollActiveTabIntoView();
		renderNav();
	}

	function scrollActiveTabIntoView() {
		var active = els.tabs.querySelector(".tab.active");
		if (!active) {
			return;
		}
		var target =
			active.offsetLeft -
			els.tabs.offsetLeft -
			(els.tabs.clientWidth - active.offsetWidth) / 2;
		var max = els.tabs.scrollWidth - els.tabs.clientWidth;
		if (target < 0) {
			target = 0;
		}
		if (target > max) {
			target = max;
		}
		els.tabs.scrollLeft = target;
	}

	function visibleSubgroups(group) {
		var set = {};
		var list = [];
		state.actions.forEach(function (action) {
			if (action.group !== group) {
				return;
			}
			if (!action.subgroup) {
				return;
			}
			if (set[action.subgroup]) {
				return;
			}
			set[action.subgroup] = true;
			list.push(action.subgroup);
		});
		if (group === "Send to Mac" && !set["Receive from Mac"]) {
			list.push("Receive from Mac");
		}
		return list;
	}

	function setFilter(value) {
		state.filter = value || "";
		els.filterInput.value = state.filter;
		renderGrid();
		var main = document.querySelector("main");
		if (main) {
			main.scrollTop = 0;
		}
	}

	function renderGrid() {
		stopSystemTimer();
		normalizeGroup();
		applyViewState();
		clear(els.grid);
		renderTabs();
		if (state.view.minimal) {
			syncFsBar();
			return;
		}
		var onActionSurface =
			state.group === "@home" || !isSpecialPage(state.group);
		els.filterbar.hidden = !onActionSurface;
		var query = state.filter.trim().toLowerCase();
		if (query && onActionSurface) {
			renderSearchResults(query);
			syncFsBar();
			return;
		}
		els.filterCount.hidden = true;
		els.filterClear.hidden = true;
		if (isSpecialPage(state.group)) {
			renderSpecialPage(state.group);
		} else {
			renderGroupPage(state.group);
		}
		syncFsBar();
	}

	var statusTimer = null;

	function setStatus(kind, text) {
		els.statusText.textContent = text;
		els.statusText.className = "status-text " + kind;
		els.statusTime.textContent =
			new Date().toLocaleTimeString([], {
				hour: "2-digit",
				minute: "2-digit"
			});
		if (statusTimer) {
			clearTimeout(statusTimer);
			statusTimer = null;
		}
		// Success messages settle back to the neutral line after a few
		// seconds; errors stay put until the next result replaces them.
		if (kind === "ok") {
			statusTimer = setTimeout(function () {
				statusTimer = null;
				if (els.statusText.textContent === text) {
					els.statusText.textContent = "Ready";
					els.statusText.className = "status-text";
				}
			}, 5000);
		}
	}

	function flashTileDone(button) {
		if (!button || !button.classList) {
			return;
		}
		button.classList.add("done");
		setTimeout(function () {
			button.classList.remove("done");
		}, 1600);
	}

	var dialogResolve = null;
	var dialogHasInput = false;
	var dialogUseSecret = false;
	var dialogRange = false;

	function openDialog(options) {
		return new Promise(function (resolve) {
			if (dialogResolve) {
				var previous = dialogResolve;
				dialogResolve = null;
				previous(null);
			}
			dialogResolve = resolve;
			dialogHasInput = !!options.input;
			dialogUseSecret = !!options.input && !!options.secret;
			dialogRange = !!options.range;
			els.mTitle.textContent = options.title || "";
			els.mMsg.textContent = options.message || "";
			els.mMsg.hidden = !options.message;
			els.mInput.hidden =
				dialogRange || dialogUseSecret || !options.input;
			els.mInput.value = "";
			els.mInput.placeholder = options.placeholder || "";
			els.mInput.rows = options.multiline ? 5 : 1;
			els.mSecret.hidden = !dialogUseSecret;
			els.mSecret.value = "";
			els.mSecret.placeholder = options.placeholder || "";
			els.mRangeWrap.hidden = !dialogRange;
			if (dialogRange) {
				var bounds = options.range || {};
				var low =
					typeof bounds.min === "number" ? bounds.min : 0;
				var high =
					typeof bounds.max === "number" ? bounds.max : 100;
				var initial =
					typeof bounds.value === "number"
						? bounds.value
						: low;
				els.mRange.min = String(low);
				els.mRange.max = String(high);
				els.mRange.value = String(initial);
				els.mRangeValue.textContent = String(initial);
			}
			els.mOutput.hidden = !options.output;
			els.mOutput.value = options.output || "";
			els.mCancel.hidden = options.cancel === false;
			els.mAlt2.hidden = !options.alt2;
			els.mAlt2.textContent =
				options.alt2 || "Add to favorites";
			els.mAlt.hidden = !options.alt;
			els.mAlt.textContent =
				options.alt || "Hide this button";
			els.mOk.textContent = options.ok || "OK";
			els.mOk.className =
				"btn " + (options.danger ? "danger" : "primary");
			els.modal.hidden = false;
			setTimeout(function () {
				if (dialogRange) {
					els.mRange.focus();
				} else if (dialogUseSecret) {
					els.mSecret.focus();
				} else if (options.input) {
					els.mInput.focus();
				} else {
					els.mOk.focus();
				}
			}, 40);
		});
	}

	function closeDialog(value) {
		els.modal.hidden = true;
		if (dialogUseSecret) {
			els.mSecret.value = "";
		}
		var resolve = dialogResolve;
		dialogResolve = null;
		if (resolve) {
			resolve(value);
		}
	}

	function submitDialog() {
		if (!dialogHasInput) {
			closeDialog(true);
			return;
		}
		if (dialogRange) {
			closeDialog(els.mRange.value);
			return;
		}
		var field = dialogUseSecret ? els.mSecret : els.mInput;
		var value = field.value;
		if (!value.trim()) {
			field.classList.remove("shake");
			void field.offsetWidth;
			field.classList.add("shake");
			field.focus();
			return;
		}
		closeDialog(value);
	}

	async function hideAction(action) {
		if (state.busy) {
			return;
		}
		if (isHidden(action.name)) {
			return;
		}
		state.layout.hidden.push(action.name);
		await saveLayout(
			action.label + " hidden. Restore it in Arrange."
		);
	}

	async function favoriteAction(action) {
		if (state.busy) {
			return;
		}
		var index = state.layout.pinned.indexOf(action.name);
		if (index >= 0) {
			state.layout.pinned.splice(index, 1);
			await saveLayout(
				action.label + " removed from favorites."
			);
			return;
		}
		state.layout.pinned.push(action.name);
		await saveLayout(action.label + " added to favorites.");
	}

	async function showActionInfo(action) {
		if (state.busy) {
			return;
		}
		var message =
			action.note || "Runs this button on your Mac.";
		var choice = await openDialog({
			title: action.label,
			message: message + "\n\nRun it now?",
			ok: "Run",
			alt2: isPinned(action.name)
				? "\u2605 Remove from favorites"
				: "\u2606 Add to favorites",
			alt: "Hide this button"
		});
		if (choice === "alt2") {
			await favoriteAction(action);
			return;
		}
		if (choice === "alt") {
			await hideAction(action);
			return;
		}
		if (!choice) {
			return;
		}
		var button =
			els.grid.querySelector(
				'[data-action="' + action.name + '"]'
			) ||
			els.quick.querySelector(
				'[data-action="' + action.name + '"]'
			);
		await runAction(
			action,
			button || document.createElement("button")
		);
	}

	function releaseShotImage() {
		if (state.shotUrl) {
			if (state.shotUrl.indexOf("blob:") === 0) {
				URL.revokeObjectURL(state.shotUrl);
			}
			state.shotUrl = "";
			els.shotImage.removeAttribute("src");
		}
	}

	function closeScreenshotOptions() {
		els.shotModal.hidden = true;
		releaseShotImage();
	}

	function setShotChoicesEnabled(enabled) {
		[
			els.shotCopy,
			els.shotSave,
			els.shotPhone,
			els.shotDelete
		].forEach(function (button) {
			button.disabled = !enabled;
		});
	}

	function openScreenshotOptions() {
		releaseShotImage();
		setShotChoicesEnabled(true);
		els.shotMsg.textContent =
			"Screenshot captured. Choose what to do with it.";
		els.shotChoices.hidden = false;
		els.shotPhoneActions.hidden = true;
		els.shotPhoneView.hidden = true;
		els.shotModal.hidden = false;
	}

	async function screenshotChoice(path, fallback) {
		try {
			var data = await api(path, {
				method: "POST",
				body: "{}"
			});
			setStatus("ok", data.message || fallback);
			els.shotMsg.textContent = data.message || fallback;
			if (path === "/screenshot/delete") {
				setShotChoicesEnabled(false);
				els.shotPhoneView.hidden = true;
				els.shotPhoneActions.hidden = true;
			}
		} catch (err) {
			setStatus("err", err.message || fallback);
			els.shotMsg.textContent = err.message || fallback;
		}
	}

	async function showShotOnPhone() {
		try {
			if (!state.shotUrl) {
				var response = await fetch("/screenshot/image", {
					headers: await authHeaders(),
					cache: "no-store"
				});
				if (!response.ok) {
					var detail = await response
						.json()
						.catch(function () {
							return null;
						});
					throw new Error(
						(detail && detail.message) ||
							"Could not load the screenshot."
					);
				}
				var blob = await response.blob();
				// The panel CSP allows data: images but not blob: images, so convert
				// the authenticated fetch result into a data URL before displaying it.
				state.shotUrl = await new Promise(function (
					resolve,
					reject
				) {
					var reader = new FileReader();
					reader.onload = function () {
						resolve(reader.result);
					};
					reader.onerror = function () {
						reject(
							new Error("Could not display the screenshot.")
						);
					};
					reader.readAsDataURL(blob);
				});
			}
			els.shotImage.src = state.shotUrl;
			els.shotChoices.hidden = true;
			els.shotPhoneActions.hidden = false;
			els.shotPhoneView.hidden = false;
		} catch (err) {
			els.shotMsg.textContent =
				err.message || "Could not load the screenshot.";
		}
	}

	async function sendFilesToMac() {
		if (blockedBySpectate()) {
			return;
		}
		if (state.busy) {
			return;
		}
		state.busy = true;
		var input = document.createElement("input");
		input.type = "file";
		input.multiple = true;
		input.accept = "*/*";
		input.style.display = "none";
		document.body.appendChild(input);

		var files = await new Promise(function (resolve) {
			input.addEventListener("change", function () {
				var selected = input.files
					? Array.prototype.slice.call(input.files)
					: [];
				input.remove();
				resolve(selected);
			});
			input.addEventListener("cancel", function () {
				input.remove();
				resolve([]);
			});
			input.click();
		});

		if (!files.length) {
			setStatus("info", "No files selected.");
			state.busy = false;
			return;
		}

		var total = files.length;
		var results = new Array(total);
		var completed = 0;

		function formatSize(bytes) {
			if (bytes >= 1048576) {
				return (bytes / 1048576).toFixed(1) + " MB";
			}
			return (bytes / 1024).toFixed(1) + " KB";
		}

		function renderProgress() {
			var ok = 0;
			var fail = 0;
			var lines = [];
			for (var i = 0; i < results.length; i++) {
				var r = results[i];
				if (!r) {
					continue;
				}
				lines.push(r.line);
				if (r.ok) {
					ok++;
				} else {
					fail++;
				}
			}
			var summary =
				ok +
				" of " +
				total +
				" file" +
				(total === 1 ? "" : "s") +
				" sent";
			if (fail) {
				summary += ", " + fail + " failed";
			}
			summary += ".";
			var text = lines.join("\n");
			if (total > 1 || completed === total) {
				text = text ? text + "\n" + summary : summary;
			}
			setStatus(fail ? "err" : completed === total ? "ok" : "busy", text);
		}

		function readFileAsBase64(file) {
			return new Promise(function (resolve, reject) {
				var reader = new FileReader();
				reader.onload = function () {
					var result = String(reader.result || "");
					var comma = result.indexOf(",");
					resolve(comma >= 0 ? result.slice(comma + 1) : result);
				};
				reader.onerror = function () {
					reject(new Error("Could not read file."));
				};
				reader.readAsDataURL(file);
			});
		}

		async function uploadOne(index) {
			var file = files[index];
			if (file.size > 10 * 1024 * 1024) {
				results[index] = {
					ok: false,
					line: "Failed: " + file.name + " (too large, max 10 MB)"
				};
				completed++;
				renderProgress();
				return;
			}
			try {
				var base64 = await readFileAsBase64(file);
				await api("/file", {
					method: "POST",
					body: JSON.stringify({ name: file.name, data: base64 })
				});
				results[index] = {
					ok: true,
					line: "Sent \u2713 " + file.name + " (" + formatSize(file.size) + ")"
				};
			} catch (err) {
				results[index] = {
					ok: false,
					line:
						"Failed: " +
						file.name +
						" (" +
						(err.message || "failed") +
						")"
				};
			}
			completed++;
			renderProgress();
		}

		setStatus(
			"busy",
			"Sending " + total + " file" + (total === 1 ? "" : "s") + "\u2026"
		);

		var limit = Math.min(4, total);
		var next = 0;
		async function worker() {
			while (next < total) {
				var index = next++;
				await uploadOne(index);
			}
		}
		var workers = [];
		for (var w = 0; w < limit; w++) {
			workers.push(worker());
		}
		await Promise.all(workers);
		state.busy = false;
	}

	async function copyShotToPhone() {
		try {
			if (!state.shotUrl) {
				await showShotOnPhone();
			}
			// Try the Clipboard API so the image is directly pasteable.
			var response = await fetch("/screenshot/image", {
				headers: await authHeaders(),
				cache: "no-store"
			});
			if (!response.ok) {
				throw new Error("Could not load the screenshot.");
			}
			var blob = await response.blob();
			if (
				window.navigator &&
				navigator.clipboard &&
				typeof navigator.clipboard.write === "function" &&
				typeof ClipboardItem !== "undefined"
			) {
				try {
					await navigator.clipboard.write([
						new ClipboardItem({ [blob.type || "image/png"]: blob })
					]);
					els.shotMsg.textContent =
						"Copied to phone clipboard. Paste anywhere.";
					setStatus("ok", "Copied to phone clipboard.");
					return;
				} catch (clipErr) {
					// Fall through to the manual save hint below.
				}
			}
			// Clipboard API unavailable (e.g. plain HTTP) — show the image
			// so it can be long-pressed to save/share.
			els.shotPhoneView.hidden = false;
			els.shotPhoneActions.hidden = false;
			els.shotChoices.hidden = true;
			els.shotMsg.textContent =
				"Clipboard copy is not available here. Long-press the image to save or share it.";
		} catch (err) {
			els.shotMsg.textContent =
				err.message || "Could not copy to phone.";
		}
	}

	function bytesToBase64(bytes) {
		var binary = "";
		for (var i = 0; i < bytes.length; i += 8192) {
			binary += String.fromCharCode.apply(
				null,
				bytes.subarray(i, Math.min(i + 8192, bytes.length))
			);
		}
		return btoa(binary);
	}

	function bytesToBigInt(bytes) {
		var hex = "";
		for (var i = 0; i < bytes.length; i++) {
			hex += ("0" + bytes[i].toString(16)).slice(-2);
		}
		return BigInt("0x" + hex);
	}

	function bigIntToBytes(value, length) {
		var hex = value.toString(16);
		if (hex.length % 2) {
			hex = "0" + hex;
		}
		if (hex.length > length * 2) {
			hex = hex.slice(-length * 2);
		}
		while (hex.length < length * 2) {
			hex = "0" + hex;
		}
		var out = new Uint8Array(length);
		for (var i = 0; i < length; i++) {
			out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
		}
		return out;
	}

	function modPow(base, exponent, modulus) {
		var result = 1n;
		base %= modulus;
		while (exponent > 0n) {
			if (exponent & 1n) {
				result = (result * base) % modulus;
			}
			exponent >>= 1n;
			base = (base * base) % modulus;
		}
		return result;
	}

	// Compact SHA-256 for RSA-OAEP. WebCrypto's subtle API is unavailable on a
	// plain-HTTP LAN page, so the phone hashes and does modular exponentiation
	// with plain JavaScript instead.
	var SHA256_K = new Uint32Array([
		0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
		0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
		0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
		0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
		0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
		0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
		0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
		0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
		0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
		0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
		0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
		0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
		0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
		0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
		0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
		0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
	]);

	function rotr32(value, bits) {
		return (value >>> bits) | (value << (32 - bits));
	}

	function sha256Bytes(data) {
		var h = new Uint32Array([
			0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
			0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
		]);
		var length = Math.ceil((data.length + 9) / 64) * 64;
		var padded = new Uint8Array(length);
		padded.set(data, 0);
		padded[data.length] = 0x80;
		var view = new DataView(padded.buffer);
		view.setUint32(length - 8, Math.floor(data.length / 0x20000000));
		view.setUint32(length - 4, (data.length * 8) >>> 0);
		var words = new Uint32Array(64);

		for (var block = 0; block < length; block += 64) {
			for (var i = 0; i < 16; i++) {
				words[i] = view.getUint32(block + i * 4);
			}
			for (i = 16; i < 64; i++) {
				var x = words[i - 15];
				var y = words[i - 2];
				var small0 = rotr32(x, 7) ^ rotr32(x, 18) ^ (x >>> 3);
				var small1 = rotr32(y, 17) ^ rotr32(y, 19) ^ (y >>> 10);
				words[i] = (words[i - 16] + small0 + words[i - 7] + small1) >>> 0;
			}
			var a = h[0], b = h[1], c = h[2], d = h[3];
			var e = h[4], f = h[5], g = h[6], hh = h[7];
			for (var round = 0; round < 64; round++) {
				var big1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
				var choose = (e & f) ^ (~e & g);
				var temp1 =
					(hh + big1 + choose + SHA256_K[round] + words[round]) >>> 0;
				var big0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
				var majority = (a & b) ^ (a & c) ^ (b & c);
				var temp2 = (big0 + majority) >>> 0;
				hh = g;
				g = f;
				f = e;
				e = (d + temp1) >>> 0;
				d = c;
				c = b;
				b = a;
				a = (temp1 + temp2) >>> 0;
			}
			h[0] = (h[0] + a) >>> 0;
			h[1] = (h[1] + b) >>> 0;
			h[2] = (h[2] + c) >>> 0;
			h[3] = (h[3] + d) >>> 0;
			h[4] = (h[4] + e) >>> 0;
			h[5] = (h[5] + f) >>> 0;
			h[6] = (h[6] + g) >>> 0;
			h[7] = (h[7] + hh) >>> 0;
		}
		var digest = new Uint8Array(32);
		for (i = 0; i < 8; i++) {
			digest[i * 4] = (h[i] >>> 24) & 0xff;
			digest[i * 4 + 1] = (h[i] >>> 16) & 0xff;
			digest[i * 4 + 2] = (h[i] >>> 8) & 0xff;
			digest[i * 4 + 3] = h[i] & 0xff;
		}
		return digest;
	}

	var OAEP_LHASH_EMPTY = sha256Bytes(new Uint8Array(0));

	function mgf1(seed, length) {
		var out = new Uint8Array(length);
		var block = new Uint8Array(seed.length + 4);
		block.set(seed, 0);
		var filled = 0;
		for (var counter = 0; filled < length; counter++) {
			block[seed.length] = (counter >>> 24) & 0xff;
			block[seed.length + 1] = (counter >>> 16) & 0xff;
			block[seed.length + 2] = (counter >>> 8) & 0xff;
			block[seed.length + 3] = counter & 0xff;
			var digest = sha256Bytes(block);
			var take = Math.min(digest.length, length - filled);
			out.set(digest.subarray(0, take), filled);
			filled += take;
		}
		return out;
	}

	function oaepEncode(message, size) {
		var hLen = OAEP_LHASH_EMPTY.length;
		if (message.length > size - 2 * hLen - 2) {
			throw new Error("That value is too long to encrypt.");
		}
		var db = new Uint8Array(size - hLen - 1);
		db.set(OAEP_LHASH_EMPTY, 0);
		db[db.length - message.length - 1] = 1;
		db.set(message, db.length - message.length);
		var seed = new Uint8Array(hLen);
		window.crypto.getRandomValues(seed);
		var dbMask = mgf1(seed, db.length);
		for (var i = 0; i < db.length; i++) {
			db[i] ^= dbMask[i];
		}
		var seedMask = mgf1(db, hLen);
		for (i = 0; i < seed.length; i++) {
			seed[i] ^= seedMask[i];
		}
		var encoded = new Uint8Array(size);
		encoded.set(seed, 1);
		encoded.set(db, 1 + hLen);
		return encoded;
	}

	// Tiny RSA-OAEP-SHA256 encryptor. WebCrypto.subtle is unavailable on a
	// plain-HTTP LAN page, so this uses BigInt plus the helpers above.
	function encryptSecret(value) {
		var info = state.crypto || {};
		if (
			typeof BigInt === "undefined" ||
			!window.crypto ||
			!window.crypto.getRandomValues ||
			!info.n ||
			!info.e ||
			info.scheme !== SECRET_SCHEME
		) {
			throw new Error(ENCRYPTION_ERROR);
		}
		var modulus = BigInt("0x" + info.n);
		var exponent = BigInt("0x" + info.e);
		var size = Math.ceil(modulus.toString(2).length / 8);
		var message = new TextEncoder().encode(value);
		var encoded = oaepEncode(message, size);
		var cipher = modPow(bytesToBigInt(encoded), exponent, modulus);
		return bytesToBase64(bigIntToBytes(cipher, size));
	}

	// Post-dialog execution shared by runAction and the live volume
	// sliders. Same payload, spectate block and error handling as the
	// dialog path; options.quiet (debounced volume sends) drops the
	// per-send status/dialogue so sliding does not spam modals, and
	// options.keepBusy === false leaves state.busy to the caller so
	// rapid sends are not dropped by runAction's busy gate.
	async function executeAction(action, text, button, options) {
		options = options || {};
		var quiet = !!options.quiet;
		var keepBusy = options.keepBusy !== false;
		if (blockedBySpectate()) {
			return false;
		}
		var body = { text: text };
		if (
			action.input &&
			action.input.secret &&
			text !== null
		) {
			try {
				body.text = encryptSecret(text);
				body.enc = SECRET_SCHEME;
			} catch (err) {
				setStatus("err", err.message);
				return false;
			}
		}

		if (keepBusy) {
			state.busy = true;
		}
		if (button) {
			button.classList.add("busy");
			button.setAttribute("aria-busy", "true");
		}
		if (!quiet) {
			setStatus("busy", action.label + "...");
		}

		try {
			var data = await api(
				"/action/" + encodeURIComponent(action.name),
				{
					method: "POST",
					body: JSON.stringify(body)
				}
			);
			if (data.ok) {
				flashTileDone(button);
				if (!quiet) {
					setStatus(
						"ok",
						action.label + " - " + (data.message || "Done")
					);
				}
				pollStatus();
				if (action.name === "screenshot" && !quiet) {
					openScreenshotOptions();
					return true;
				}
				if (data.output && !quiet) {
					var outputMessage = "";
					if (action.name === "clipboard_get") {
						outputMessage =
							"This is the raw Mac clipboard. It can contain passwords, 2FA codes, or private text. The activity log records which device read it.";
					}
					openDialog({
						title: action.label,
						message: outputMessage,
						output: data.output,
						ok: "Done",
						cancel: false
					});
				}
				return true;
			}
			setStatus(
				"err",
				action.label + " - " + (data.message || "Failed")
			);
			if (!quiet) {
				var msg = data.message || "The action failed.";
				if (
					typeof msg === "string" &&
					msg.indexOf("Server tab") === -1 &&
					msg.toLowerCase().indexOf("server log") !== -1
				) {
					msg += " Open MacSide → Server tab → Server output.";
				}
				openDialog({
					title: action.label,
					message: msg,
					ok: "OK",
					cancel: false
				});
			}
			return false;
		} catch (err) {
			if (err.status === 401) {
				forgetToken();
				els.tokenInput.value = "";
				showLock(
					"That token was not accepted. Check the Terminal on your Mac."
				);
				return false;
			}
			setStatus("err", err.message || "Failed");
			if (!quiet) {
				openDialog({
					title: "Could not run " + action.label,
					message: err.message || "Failed",
					ok: "OK",
					cancel: false
				});
			}
			return false;
		} finally {
			if (keepBusy) {
				state.busy = false;
			}
			if (button) {
				button.classList.remove("busy");
				button.removeAttribute("aria-busy");
			}
		}
	}

	async function runAction(action, button) {
		if (blockedBySpectate()) {
			return;
		}
		if (state.busy) {
			return;
		}

		if (action.confirm) {
			var message =
				action.confirm_text ||
				(action.note ? action.note + "\n\n" : "") +
					"Run this on the Mac?";
			var confirmed = await openDialog({
				title: action.label,
				message: message,
				ok: action.confirm_ok || "Run",
				danger: true
			});
			if (!confirmed) {
				return;
			}
		}

		var text = null;
		if (action.name === "send_file") {
			await sendFilesToMac();
			return;
		} else if (action.name === "audio_output_select") {
			text = await openOutputPicker();
			if (text === null) {
				return;
			}
		} else if (action.input) {
			var value = await openDialog({
				title: action.label,
				message:
					(action.input.label || "Enter text:") +
					(action.note ? "\n\n" + action.note : ""),
				input: true,
				secret: !!action.input.secret,
				multiline: !!action.input.multiline,
				placeholder: action.input.placeholder || "",
				range: action.input.range || null,
				ok: "Send"
			});
			if (value === null) {
				return;
			}
			text = value;
		}

		return executeAction(action, text, button);
	}

	// ---- Button arrangement ------------------------------------------------
	function layoutButton(
		text,
		title,
		disabled,
		activeClass,
		handler
	) {
		var button = document.createElement("button");
		button.type = "button";
		button.className =
			"layout-btn" + (activeClass ? " " + activeClass : "");
		button.textContent = text;
		button.title = title;
		button.setAttribute("aria-label", title);
		if (disabled) {
			button.disabled = true;
		}
		button.addEventListener("click", handler);
		return button;
	}

	function renderLayout() {
		clear(els.layoutList);
		state.actions.forEach(function (action, index) {
			var row = document.createElement("div");
			row.className = "layout-row";

			var info = document.createElement("div");
			info.className = "layout-info";
			var name = document.createElement("strong");
			name.className = "layout-name";
			name.textContent = action.icon + "  " + action.label;
			var note = document.createElement("span");
			note.className = "layout-note";
			note.textContent =
				action.group +
				(action.note ? " \u2014 " + action.note : "");
			info.appendChild(name);
			info.appendChild(note);

			var controls = document.createElement("div");
			controls.className = "layout-actions";
			controls.appendChild(
				layoutButton(
					"\u2191",
					"Move " + action.label + " up",
					index === 0,
					"",
					function () {
						moveAction(action.name, -1);
					}
				)
			);
			controls.appendChild(
				layoutButton(
					"\u2193",
					"Move " + action.label + " down",
					index === state.actions.length - 1,
					"",
					function () {
						moveAction(action.name, 1);
					}
				)
			);
			var pinned = isPinned(action.name);
			controls.appendChild(
				layoutButton(
					pinned ? "\u2605" : "\u2606",
					pinned
						? "Unpin " + action.label
						: "Pin " + action.label,
					false,
					pinned ? "pinned" : "",
					function () {
						togglePin(action.name);
					}
				)
			);
			var hidden = isHidden(action.name);
			controls.appendChild(
				layoutButton(
					hidden ? "Show" : "Hide",
					hidden
						? "Show " + action.label
						: "Hide " + action.label,
					false,
					hidden ? "is-hidden" : "",
					function () {
						toggleHidden(action.name);
					}
				)
			);

			row.appendChild(info);
			row.appendChild(controls);
			els.layoutList.appendChild(row);
		});
	}

	function moveAction(name, direction) {
		var index = -1;
		for (var i = 0; i < state.actions.length; i++) {
			if (state.actions[i].name === name) {
				index = i;
				break;
			}
		}
		var target = index + direction;
		if (
			index < 0 ||
			target < 0 ||
			target >= state.actions.length
		) {
			return;
		}
		var moved = state.actions.splice(index, 1)[0];
		state.actions.splice(target, 0, moved);
		saveLayout();
	}

	function togglePin(name) {
		var index = state.layout.pinned.indexOf(name);
		if (index >= 0) {
			state.layout.pinned.splice(index, 1);
		} else {
			state.layout.pinned.push(name);
		}
		saveLayout();
	}

	function toggleHidden(name) {
		var index = state.layout.hidden.indexOf(name);
		if (index >= 0) {
			state.layout.hidden.splice(index, 1);
		} else {
			state.layout.hidden.push(name);
		}
		saveLayout();
	}

	function applyLocalLayout() {
		renderQuick();
		renderNav();
		renderGrid();
		renderLayout();
	}

	async function saveLayout(successMessage) {
		if (blockedBySpectate()) {
			return;
		}
		var payload = {
			order: state.actions.map(function (action) {
				return action.name;
			}),
			hidden: state.layout.hidden.slice(),
			pinned: state.layout.pinned.slice()
		};
		applyLocalLayout();
		try {
			var data = await api("/layout", {
				method: "POST",
				body: JSON.stringify(payload)
			});
			if (data.layout) {
				state.layout = {
					order: Array.isArray(data.layout.order)
						? data.layout.order.slice()
						: [],
					hidden: Array.isArray(data.layout.hidden)
						? data.layout.hidden.slice()
						: [],
					pinned: Array.isArray(data.layout.pinned)
						? data.layout.pinned.slice()
						: []
				};
			}
			setStatus("ok", successMessage || "Layout saved.");
		} catch (err) {
			setStatus(
				"err",
				err.message || "Could not save layout."
			);
			loadActions().then(renderLayout);
		}
	}

	els.bottomNav.addEventListener("click", function (event) {
		var button = event.target.closest(".nav-btn");
		if (!button) {
			return;
		}
		goToNavSection(button.getAttribute("data-nav"));
	});
	els.fsMenuBtn.addEventListener("click", function () {
		setTopMenuOpen(els.topMenu.hidden);
	});
	els.topMenu.addEventListener("click", function (event) {
		var item = event.target.closest("[data-nav]");
		if (!item) {
			return;
		}
		setTopMenuOpen(false);
		goToNavSection(item.getAttribute("data-nav"));
	});
	document.addEventListener("click", function (event) {
		if (
			els.topMenu &&
			!els.topMenu.hidden &&
			!event.target.closest("#fsBar")
		) {
			setTopMenuOpen(false);
		}
	});
	document.addEventListener("keydown", function (event) {
		if (
			event.key === "Escape" &&
			els.topMenu &&
			!els.topMenu.hidden
		) {
			setTopMenuOpen(false);
			els.fsMenuBtn.focus();
		}
	});
	els.viewMinimal.addEventListener("click", function () {
		setViewFlag("minimal", !state.view.minimal);
	});
	els.viewQuick.addEventListener("click", function () {
		setViewFlag("quick", !state.view.quick);
	});
	els.viewStatus.addEventListener("click", function () {
		setViewFlag("status", !state.view.status);
	});
	els.viewDensity.addEventListener("click", toggleDensity);
	els.viewDescriptions.addEventListener("click", function () {
		setViewFlag("descriptions", !state.view.descriptions);
	});
	els.statusStrip.addEventListener("click", function (event) {
		var chip =
			event.target && event.target.closest
				? event.target.closest("[data-chip]")
				: null;
		if (!chip) {
			return;
		}
		var id = chip.getAttribute("data-chip");
		if (id === "vol") {
			openVolume();
		} else if (id === "battery") {
			openBattery();
		} else if (id === "now") {
			openPlayerControls();
		} else if (id === "output") {
			var outputAction = findAction("audio_output_select");
			if (outputAction) {
				runAction(outputAction, chip);
			}
		} else if (id === "sys") {
			openSysSheet();
		} else {
			openChipInfo(id);
		}
	});
	els.batteryClose.addEventListener("click", closeBattery);
	els.batteryModal.addEventListener("click", function (event) {
		if (event.target === els.batteryModal) {
			closeBattery();
		}
	});
	els.sysClose.addEventListener("click", closeSysSheet);
	els.sysModal.addEventListener("click", function (event) {
		if (event.target === els.sysModal) {
			closeSysSheet();
		}
	});
	els.chipInfoClose.addEventListener("click", closeChipInfo);
	els.chipInfoModal.addEventListener("click", function (event) {
		if (event.target === els.chipInfoModal) {
			closeChipInfo();
		}
	});
	els.viewAll.addEventListener("click", showAllGroups);
	els.viewClose.addEventListener("click", closeView);
	els.viewModal.addEventListener("click", function (event) {
		if (event.target === els.viewModal) {
			closeView();
		}
	});
	els.playerModal.addEventListener("click", function (event) {
		if (event.target === els.playerModal) {
			closePlayerControls();
		}
	});
	els.playerVolume.addEventListener("input", function () {
		var value = parseInt(els.playerVolume.value, 10) || 0;
		els.playerVolumeValue.textContent = value + "%";
		playerVolumeSender.send(value);
	});
	els.playerVolume.addEventListener("change", function () {
		playerVolumeSender.flush();
	});
	els.playerVolume.addEventListener("pointerdown", function () {
		playerVolumeActive = true;
	});
	els.playerVolume.addEventListener("focus", function () {
		playerVolumeActive = true;
	});
	els.playerVolume.addEventListener("blur", function () {
		playerVolumeActive = false;
	});
	document.addEventListener("pointerup", function () {
		playerVolumeActive = false;
	});
	document.addEventListener("pointercancel", function () {
		playerVolumeActive = false;
	});
	els.outputPickerClose.addEventListener("click", function () {
		closeOutputPicker(null);
	});
	els.outputPickerModal.addEventListener("click", function (event) {
		if (event.target === els.outputPickerModal) {
			closeOutputPicker(null);
		}
	});
	els.guideClose.addEventListener("click", closeGuide);
	els.guideModal.addEventListener("click", function (event) {
		if (event.target === els.guideModal) {
			closeGuide();
		}
	});
	els.menuView.addEventListener("click", function () {
		closeMenu();
		openView();
	});
	els.menuClose.addEventListener("click", closeMenu);
	els.menuModal.addEventListener("click", function (event) {
		if (event.target === els.menuModal) {
			closeMenu();
		}
	});
	els.menuLayout.addEventListener("click", function () {
		closeMenu();
		renderLayout();
		els.layoutModal.hidden = false;
	});
	els.menuApps.addEventListener("click", function () {
		closeMenu();
		openAppsManager();
	});
	els.menuChips.addEventListener("click", function () {
		closeMenu();
		openChips();
	});
	els.chipsClose.addEventListener("click", closeChips);
	els.chipsModal.addEventListener("click", function (event) {
		if (event.target === els.chipsModal) {
			closeChips();
		}
	});
	els.menuScripts.addEventListener("click", function () {
		closeMenu();
		openScriptsManager();
	});
	els.menuTheme.addEventListener("click", function () {
		closeMenu();
		openThemePicker();
	});
	els.menuShowAll.addEventListener("click", toggleShowAll);
	els.menuTerminal.addEventListener("click", toggleTerminalSetting);
	els.menuReset.addEventListener("click", async function () {
		var yes = await openDialog({
			title: "Reset everything?",
			message:
				"All custom apps, scripts, scenes, clips, and your button layout" +
				" will be removed from this Mac.\n\n" +
				"A restore point is saved first, so you can undo this in Backup.",
			ok: "Reset to default",
			danger: true
		});
		if (!yes) {
			return;
		}
		els.menuReset.disabled = true;
		try {
			var data = await api("/reset", { method: "POST" });
			closeMenu();
			await loadActions();
			normalizeGroup();
			renderGrid();
			renderNav(state.group);
			renderQuick();
			setStatus("ok", data.message || "Reset to default.");
		} catch (err) {
			setStatus("err", err.message || "Could not reset MacSide.");
		} finally {
			els.menuReset.disabled = false;
		}
	});
	els.layoutClose.addEventListener("click", function () {
		els.layoutModal.hidden = true;
	});
	els.layoutModal.addEventListener(
		"click",
		function (event) {
			if (event.target === els.layoutModal) {
				els.layoutModal.hidden = true;
			}
		}
	);
	els.layoutReset.addEventListener(
		"click",
		async function () {
			try {
				await api("/layout", {
					method: "POST",
					body: JSON.stringify({
						order: [],
						hidden: [],
						pinned: DEFAULT_PINNED.slice()
					})
				});
				await loadActions();
				renderLayout();
				setStatus("ok", "Layout reset to default.");
			} catch (err) {
				setStatus(
					"err",
					err.message || "Could not reset layout."
				);
			}
		}
	);

	els.filterInput.addEventListener("input", function () {
		setFilter(els.filterInput.value);
	});
	els.filterInput.addEventListener(
		"keydown",
		function (event) {
			if (event.key === "Escape") {
				setFilter("");
				els.filterInput.blur();
				if (isFullscreen()) {
					setFsSearchOpen(false);
				}
			}
		}
	);
	els.filterClear.addEventListener("click", function () {
		setFilter("");
		if (isFullscreen()) {
			setFsSearchOpen(false);
		} else {
			els.filterInput.focus();
		}
	});
	els.fsSearchBtn.addEventListener("click", function () {
		setFsSearchOpen(
			!document.body.classList.contains("fs-search-open")
		);
	});
	els.fsExitBtn.addEventListener("click", toggleFullscreen);
	els.brightnessClose.addEventListener("click", closeBrightness);
	els.brightnessModal.addEventListener("click", function (event) {
		if (event.target === els.brightnessModal) {
			closeBrightness();
		}
	});
	els.brightnessModal
		.querySelectorAll(".brightness-preset")
		.forEach(function (button) {
			button.addEventListener("click", function () {
				setBrightness(
					parseInt(
						button.getAttribute("data-brightness"),
						10
					) || 0
				);
			});
		});
	els.brightnessRange.addEventListener("input", function () {
		var percent = clampPercent(els.brightnessRange.value);
		els.brightnessValue.textContent = percent + "%";
		if (!isSpectate()) {
			queueBrightness(percent);
		}
	});
	els.brightnessRange.addEventListener("change", function () {
		setBrightness(clampPercent(els.brightnessRange.value));
	});
	els.brightnessRange.addEventListener("pointerdown", function () {
		brightnessSliderActive = true;
	});
	els.brightnessRange.addEventListener("focus", function () {
		brightnessSliderActive = true;
	});
	els.brightnessRange.addEventListener("blur", function () {
		brightnessSliderActive = false;
	});
	document.addEventListener("pointerup", function () {
		brightnessSliderActive = false;
	});
	document.addEventListener("pointercancel", function () {
		brightnessSliderActive = false;
	});
	els.volumeClose.addEventListener("click", closeVolume);
	els.volumeModal.addEventListener("click", function (event) {
		if (event.target === els.volumeModal) {
			closeVolume();
		}
	});
	els.volumeModal
		.querySelectorAll(".volume-preset")
		.forEach(function (button) {
			button.addEventListener("click", function () {
				if (blockedBySpectate()) {
					return;
				}
				var value = clampPercent(
					button.getAttribute("data-volume")
				);
				els.volumeRange.value = String(value);
				els.volumeValue.textContent = value + "%";
				volumeSender.send(value);
				volumeSender.flush();
			});
		});
	els.volumeRange.addEventListener("input", function () {
		var value = clampPercent(els.volumeRange.value);
		els.volumeValue.textContent = value + "%";
		volumeSender.send(value);
	});
	els.volumeRange.addEventListener("change", function () {
		volumeSender.flush();
	});
	els.volumeRange.addEventListener("pointerdown", function () {
		volumeSliderActive = true;
	});
	els.volumeRange.addEventListener("focus", function () {
		volumeSliderActive = true;
	});
	els.volumeRange.addEventListener("blur", function () {
		volumeSliderActive = false;
	});
	document.addEventListener("pointerup", function () {
		volumeSliderActive = false;
	});
	els.volumeMute.addEventListener("click", function () {
		var action = findAction("volume_mute");
		if (action) {
			runAction(action, els.volumeMute);
		}
	});
	els.themeBtn.addEventListener("click", openThemePicker);
	els.themeClose.addEventListener("click", closeThemePicker);
	els.themeModal.addEventListener("click", function (event) {
		if (event.target === els.themeModal) {
			closeThemePicker();
		}
	});
	els.mRange.addEventListener("input", function () {
		els.mRangeValue.textContent = els.mRange.value;
	});

	window.addEventListener("online", function () {
		if (!els.app.hidden) {
			pollStatus();
		}
	});

	els.unlockBtn.addEventListener("click", unlock);
	els.tokenInput.addEventListener(
		"keydown",
		function (event) {
			if (event.key === "Enter") {
				event.preventDefault();
				unlock();
			}
		}
	);
	els.requestBtn.addEventListener("click", requestAccess);
	els.deviceName.addEventListener(
		"keydown",
		function (event) {
			if (event.key === "Enter") {
				event.preventDefault();
				requestAccess();
			}
		}
	);

	els.menuDevices.addEventListener("click", function () {
		closeMenu();
		els.devicesModal.hidden = false;
		loadDevices();
	});
	els.devicesClose.addEventListener("click", function () {
		els.devicesModal.hidden = true;
	});
	els.devicesRefresh.addEventListener("click", loadDevices);
	els.devicesRevokeAll.addEventListener("click", async function () {
		var confirmed = await openDialog({
			title: "Revoke all devices",
			message:
				"Every pending request and approved phone will be disconnected. Each phone must pair again with a fresh QR code.",
			ok: "Revoke all",
			danger: true
		});
		if (!confirmed) {
			return;
		}
		els.devicesMsg.textContent = "Working...";
		els.devicesMsg.className = "apps-msg";
		try {
			var data = await api("/devices/revoke-all", { method: "POST" });
			els.devicesMsg.textContent =
				data.message || "All devices revoked.";
			els.devicesMsg.className = "apps-msg ok";
			await loadDevices();
		} catch (err) {
			els.devicesMsg.textContent =
				err.message || "Could not revoke the devices.";
			els.devicesMsg.className = "apps-msg err";
		}
	});
	els.devicesModal.addEventListener(
		"click",
		function (event) {
			if (event.target === els.devicesModal) {
				els.devicesModal.hidden = true;
			}
		}
	);

	els.appsClose.addEventListener("click", function () {
		els.appsModal.hidden = true;
	});
	els.appsModal.addEventListener("click", function (event) {
		if (event.target === els.appsModal) {
			els.appsModal.hidden = true;
		}
	});
	els.appAddBtn.addEventListener("click", addCustomApp);
	els.appName.addEventListener("keydown", function (event) {
		if (event.key === "Enter") {
			event.preventDefault();
			addCustomApp();
		}
	});
	els.appName.addEventListener(
		"input",
		renderAppSuggestions
	);
	els.appName.addEventListener(
		"focus",
		renderAppSuggestions
	);
	els.appName.addEventListener("blur", function () {
		setTimeout(function () {
			els.appSuggestions.hidden = true;
		}, 150);
	});

	els.scriptsClose.addEventListener("click", function () {
		els.scriptsModal.hidden = true;
	});
	els.scriptsModal.addEventListener(
		"click",
		function (event) {
			if (event.target === els.scriptsModal) {
				els.scriptsModal.hidden = true;
			}
		}
	);
	els.scriptSaveBtn.addEventListener("click", saveScript);
	els.scriptNewBtn.addEventListener("click", function () {
		resetScriptForm();
		setScriptsMessage("Ready for a new script.", "");
		els.scriptName.focus();
	});
	els.scriptName.addEventListener(
		"keydown",
		function (event) {
			if (event.key === "Enter") {
				event.preventDefault();
				els.scriptContent.focus();
			}
		}
	);

	els.mOk.addEventListener("click", submitDialog);
	els.mCancel.addEventListener("click", function () {
		closeDialog(null);
	});
	els.mAlt2.addEventListener("click", function () {
		closeDialog("alt2");
	});
	els.mAlt.addEventListener("click", function () {
		closeDialog("alt");
	});
	els.shotCopy.addEventListener("click", function () {
		screenshotChoice(
			"/screenshot/copy",
			"Could not copy to the clipboard."
		);
	});
	els.shotSave.addEventListener("click", function () {
		screenshotChoice(
			"/screenshot/save",
			"Could not save to Downloads."
		);
	});
	els.shotPhone.addEventListener("click", copyShotToPhone);
	els.shotDelete.addEventListener("click", function () {
		screenshotChoice(
			"/screenshot/delete",
			"Could not delete the screenshot."
		);
	});
	els.shotBack.addEventListener("click", function () {
		els.shotPhoneView.hidden = true;
		els.shotPhoneActions.hidden = true;
		els.shotChoices.hidden = false;
	});
	els.shotDone.addEventListener(
		"click",
		closeScreenshotOptions
	);
	els.shotClose.addEventListener(
		"click",
		closeScreenshotOptions
	);
	els.shotModal.addEventListener("click", function (event) {
		if (event.target === els.shotModal) {
			closeScreenshotOptions();
		}
	});
	els.modal.addEventListener("click", function (event) {
		if (event.target === els.modal) {
			closeDialog(null);
		}
	});
	document.addEventListener("keydown", function (event) {
		if (!els.viewModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeView();
			return;
		}
		if (!els.brightnessModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeBrightness();
			return;
		}
		if (!els.volumeModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeVolume();
			return;
		}
		if (!els.batteryModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeBattery();
			return;
		}
		if (!els.sysModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeSysSheet();
			return;
		}
		if (!els.chipInfoModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeChipInfo();
			return;
		}
		if (!els.playerModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closePlayerControls();
			return;
		}
		if (!els.outputPickerModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeOutputPicker(null);
			return;
		}
		if (!els.guideModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeGuide();
			return;
		}
		if (!els.menuModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeMenu();
			return;
		}
		if (!els.shotModal.hidden && event.key === "Escape") {
			event.preventDefault();
			closeScreenshotOptions();
			return;
		}
		if (
			!els.devicesModal.hidden &&
			event.key === "Escape"
		) {
			event.preventDefault();
			els.devicesModal.hidden = true;
			return;
		}
		if (!els.appsModal.hidden && event.key === "Escape") {
			event.preventDefault();
			els.appsModal.hidden = true;
			return;
		}
		if (
			!els.scriptsModal.hidden &&
			event.key === "Escape"
		) {
			event.preventDefault();
			els.scriptsModal.hidden = true;
			return;
		}
		if (els.modal.hidden) {
			return;
		}
		if (event.key === "Escape") {
			event.preventDefault();
			closeDialog(null);
			return;
		}
		if (
			event.key === "Enter" &&
			(event.target === els.mInput ||
				event.target === els.mSecret) &&
			!event.target.hidden
		) {
			if (
				event.metaKey ||
				event.ctrlKey ||
				event.target === els.mSecret ||
				els.mInput.rows < 3
			) {
				event.preventDefault();
				submitDialog();
			}
		}
	});

	els.topFullscreen.addEventListener("click", toggleFullscreen);
	function onFullscreenChange() {
		renderFullscreenButton();
		syncFsBar();
	}
	document.addEventListener("fullscreenchange", onFullscreenChange);
	document.addEventListener(
		"webkitfullscreenchange",
		onFullscreenChange
	);
	renderFullscreenButton();
	syncFsBar();

	els.topTerminal.addEventListener("click", openTerminal);
	els.terminalClose.addEventListener("click", closeTerminal);
	els.terminalModal.addEventListener("click", function (event) {
		if (event.target === els.terminalModal) {
			closeTerminal();
		}
	});
	els.terminalBlank.addEventListener("click", runBlankTerminal);
	els.terminalRunCmd.addEventListener("click", runTerminalCommand);
	els.terminalSaveCmd.addEventListener("click", saveTerminalCommand);
	els.terminalCommand.addEventListener("input", updateTerminalCommandButtons);

	var wakeLock = null;
	var wakeFailed = false;
	function requestWakeLock() {
		if (wakeLock || wakeFailed) {
			return;
		}
		try {
			if (!navigator.wakeLock) {
				return;
			}
			navigator.wakeLock
				.request("screen")
				.then(function (lock) {
					wakeLock = lock;
					lock.addEventListener("release", function () {
						wakeLock = null;
					});
				})
				.catch(function () {
					wakeFailed = true;
				});
		} catch (err) {
			wakeFailed = true;
		}
	}
	window.addEventListener("pointerdown", requestWakeLock);
	document.addEventListener(
		"visibilitychange",
		function () {
			if (document.visibilityState === "visible") {
				requestWakeLock();
			}
		}
	);

	// On phones the on-screen keyboard can cover the field being typed in. When
	// a dialog field gets focus, scroll it into the middle of its sheet once the
	// keyboard has had time to appear.
	document.addEventListener("focusin", function (event) {
		var target = event.target;
		if (
			!target ||
			!target.closest ||
			!target.closest(".sheet")
		) {
			return;
		}
		if (!/^(INPUT|TEXTAREA)$/.test(target.tagName)) {
			return;
		}
		setTimeout(function () {
			try {
				target.scrollIntoView({
					block: "center",
					behavior: "smooth"
				});
			} catch (err) {}
		}, 300);
	});

	// Enable the installable "Add to Home Screen" path where supported.
	// Browsers only allow service workers on HTTPS/localhost, so this is a
	// no-op on a plain-HTTP LAN address; the shortcut still works there.
	function registerServiceWorker() {
		if (!("serviceWorker" in navigator)) {
			return;
		}
		try {
			navigator.serviceWorker
				.register("/sw.js", { scope: "/" })
				.catch(function () {});
			var reloaded = false;
			navigator.serviceWorker.addEventListener(
				"controllerchange",
				function () {
					if (reloaded) {
						return;
					}
					reloaded = true;
					// A new service worker took control: reload once
					// so the new shell runs instead of the old panel.
					if (document.visibilityState === "visible") {
						window.location.reload();
					}
				}
			);
		} catch (err) {}
	}
	registerServiceWorker();

	boot();
})();
