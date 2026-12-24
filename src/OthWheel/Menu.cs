using System;
using System.Collections.Generic;
using System.Linq;
using UnityEngine;

namespace OthWheel;

// In-game settings menu (setup key, default F3, once a wheel setup is active). A panel on the left; the car
// stays drivable, so force feedback, steering and clutch can be tuned while driving.
// Keys: arrow up/down = choose, left/right = change (right also opens), Backspace = back, Delete = remove a
// button. The wheel's D-pad presses the arrow keys, so it works too (its camera movement is paused meanwhile).
// Every change is saved at once. The step-by-step setup (new wheel, force feedback test, rotation, shifter
// setup, share, report) is under "Setup tools" and opens the setup wizard.
internal static class Menu
{
    sealed class Item
    {
        public string Label, Help = "";
        public Func<string> Value;
        public Action<int> Change;   // -1 / +1 (left / right)
        public Action Open;          // right arrow on a section or command
        public bool Repeat = true;   // held left/right keeps changing it (numbers); off for on/off and choices
    }

    enum Page { Main, Ffb, Steering, Clutch, Camera, Buttons, Remove }

    static bool _open;
    static Page _page;
    static int _sel;
    static readonly Dictionary<Page, int> _lastSel = new();
    static string _note = "";
    static float _noteUntil;

    public static bool IsOpen => _open;
    // On the Camera page the smart camera keeps working, so its settings can be tried out while looking.
    public static bool OnCameraPage => _open && _page == Page.Camera;

    public static void Open()
    {
        _open = true;
        _page = Page.Main;
        _sel = 0;
        _waitAction = null;
        foreach (var vk in Keys) _keyDown[vk] = Win32.IsKeyDown(vk);   // a key held while opening doesn't count
        _repeatAt.Clear();
        Plugin.Info("settings menu opened");
    }

    public static void Close()
    {
        _open = false;
        _waitAction = null;
        Plugin.Info("settings menu closed");
    }

    // --- keys -------------------------------------------------------------------------------------

    const ushort VK_BACK = 0x08, VK_LEFT = 0x25, VK_UP = 0x26, VK_RIGHT = 0x27, VK_DOWN = 0x28, VK_DELETE = 0x2E;
    static readonly ushort[] Keys = { VK_BACK, VK_LEFT, VK_UP, VK_RIGHT, VK_DOWN, VK_DELETE };
    static readonly Dictionary<ushort, bool> _keyDown = new();
    static readonly Dictionary<ushort, float> _repeatAt = new();

    // A press, then repeats while held (after 0.4 s, 10 per second).
    static bool Pressed(ushort vk, float now, bool repeat = true)
    {
        bool down = Win32.IsKeyDown(vk);
        _keyDown.TryGetValue(vk, out bool was);
        _keyDown[vk] = down;
        if (down && !was) { _repeatAt[vk] = now + 0.4f; return true; }
        if (down && repeat && _repeatAt.TryGetValue(vk, out float at) && now >= at) { _repeatAt[vk] = now + 0.1f; return true; }
        return false;
    }

    // --- every frame ------------------------------------------------------------------------------

    public static void Update(float now)
    {
        FlushNumLog();
        if (!_open) return;
        try { Tick(now); }
        catch (Exception e) { Plugin.ErrorOnce("menu", e); Close(); }
    }

    static void Tick(float now)
    {
        if (Devices.Active == null) { Close(); return; }
        if (!Win32.GameHasFocus()) { foreach (var vk in Keys) _keyDown[vk] = true; return; }
        if (_waitAction != null) { WaitForButton(now); return; }

        var items = Items(_page);
        _sel = Mathf.Clamp(_sel, 0, items.Count - 1);
        if (Pressed(VK_UP, now)) _sel = (_sel + items.Count - 1) % items.Count;
        if (Pressed(VK_DOWN, now)) _sel = (_sel + 1) % items.Count;
        var it = items[_sel];
        bool right = Pressed(VK_RIGHT, now, it.Change != null && it.Repeat);
        bool left = Pressed(VK_LEFT, now, it.Change != null && it.Repeat);
        if (Pressed(VK_BACK, now, false)) { Back(); return; }
        if (Pressed(VK_DELETE, now, false) && _page == Page.Buttons) ClearButton(it);

        if (it.Change != null)
        {
            if (right) { it.Change(1); Settings.MarkSaved(); }
            if (left) { it.Change(-1); Settings.MarkSaved(); }
        }
        else if (right && it.Open != null) it.Open();
        // Left on a line without a value goes back (the wheel has no Backspace).
        else if (left && _page != Page.Main) Back();
    }

    static void Go(Page p)
    {
        _lastSel[_page] = _sel;
        _page = p;
        _sel = p == Page.Main && _lastSel.TryGetValue(p, out int s) ? s : 1;   // 0 is "Back" in sections
        // Nothing acts on the new page until every key is let go: a held D-pad right opened "Force feedback" and
        // its auto-repeat then switched force feedback off (1.1.2, JonkoMonk's log 2026-11-08).
        foreach (var vk in Keys) _keyDown[vk] = true;
        _repeatAt.Clear();
    }

    static void Back()
    {
        if (_page == Page.Main) Close();
        else Go(Page.Main);
    }

    const string DiscordShort = "discord.gg/h2hXcYgkpE";

    static string OpenDiscord()
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("https://" + DiscordShort) { UseShellExecute = true });
            Plugin.Info("opened the Discord invite in the browser");
            return "Opened in your web browser (alt-tab to it).";
        }
        catch (Exception e) { return $"Couldn't open the browser ({e.Message}). Type {DiscordShort} in it."; }
    }

    static void Note(string text)
    {
        _note = text;
        _noteUntil = Time.unscaledTime + 4f;
    }

    // --- pages ------------------------------------------------------------------------------------

    static List<Item> Items(Page p)
    {
        var list = new List<Item>();
        if (p != Page.Main) list.Add(new Item { Label = "< Back", Open = () => Go(Page.Main), Help = "Back to the main menu (or Backspace)." });
        switch (p)
        {
            case Page.Main:
                foreach (var u in UpdateNotice.All())
                {
                    var f = u;
                    list.Add(new Item
                    {
                        Label = $"{f.Mod} {f.Latest} is out", Value = () => "Nexus",
                        Open = () => Note(UpdateCheck.OpenPage(f.Url)),
                        Help = (string.IsNullOrEmpty(f.WhatsNew) ? "" : f.WhatsNew + " ") +
                               $"You have {f.Installed}. Right arrow opens its Nexus page in your web browser; nothing is downloaded by itself.",
                    });
                }
                list.Add(Section("Force feedback", Page.Ffb, "Profile, strength and every detail of the force feedback."));
                list.Add(Section("Steering & pedals", Page.Steering, "Steering lock, sensitivity, deadzones."));
                list.Add(Section("Clutch & shifter", Page.Clutch, "Real clutch, stalling, bite, H-shifter, clutch needed to shift."));
                list.Add(Section("Camera", Page.Camera, "The smart third-person camera: which side, how high, how far, what it does on slopes and among trees. You see each change at once."));
                list.Add(Section("Buttons", Page.Buttons, "Which wheel button does what."));
                list.Add(Bool("On-screen messages", Settings.ShowMessages,
                    "Yellow messages in the top-left corner: start message, gears, camera side, stalls, button presses. Off = none (except a warning when the wheel isn't found)."));
                list.Add(new Item
                {
                    Label = "Setup tools", Value = () => ">",
                    Help = "Step by step: set up a new wheel, force feedback test, wheel rotation, H-shifter setup, share your setup, support report. (Driving pauses while it's open.)",
                    Open = () => { Close(); Wizard.OpenTools(Time.unscaledTime); },
                });
                list.Add(Section("Remove the mod", Page.Remove, "Which files to delete to remove the wheel mod completely, and a button that opens their folder."));
                list.Add(new Item
                {
                    Label = "Questions? Discord", Value = () => DiscordShort,
                    Open = () => Note(OpenDiscord()),
                    Help = $"Ask in the JonkoMonk Discord (#wheel-help): {DiscordShort}. Right arrow opens it in your web browser.",
                });
                list.Add(new Item { Label = "Close", Open = Close, Help = $"Or press {Settings.SetupKey.Value}." });
                break;

            case Page.Remove:
                list.Add(new Item
                {
                    Label = "Show the mod's file in Explorer", Value = () => ">",
                    Open = () => Note(Copies.ShowInExplorer()),
                    Help = "Opens the game folder with the mod's file selected.",
                });
                foreach (var line in Copies.ToDelete())
                    list.Add(new Item
                    {
                        Label = line,
                        Help = "Close the game, then delete everything in this list (paths are inside the game folder). Installed with Install.bat? Its Uninstall.bat removes it all for you.",
                    });
                break;

            case Page.Ffb:
                list.Add(Bool("Force feedback", Ffb.Enabled, "Physics force feedback on the wheel."));
                list.Add(Choice("Profile", Ffb.Profile, "Soft, Normal, Realistic, Heavy, or Custom (your own values below). Changing a value below switches to Custom."));
                list.Add(Num("Overall strength", Ffb.StrengthTrim, 0f, 2f, 0.05f, Pct, "Multiplies every profile (100% = as designed)."));
                foreach (var d in Ffb.Details)
                {
                    var det = d;
                    list.Add(new Item
                    {
                        Label = det.Label, Help = det.Help,
                        Value = () => Ffb.GetDetail(det).ToString(det.Step < 0.01f ? "0.000" : "0.00"),
                        Change = dir => Ffb.SetDetail(det, Step(Ffb.GetDetail(det), dir, 0f, det.Max, det.Step)),
                    });
                }
                break;

            case Page.Steering:
                list.Add(Num("Full lock at", Settings.LockDegrees, 90f, 1440f, 10f, v => $"{v:0}°",
                    "Wheel rotation (lock to lock) that gives full steering lock in the car. Your wheel's own rotation is set in Setup tools."));
                list.Add(Num("Steering sensitivity", Settings.SteerGain, 0.5f, 3f, 0.05f, v => $"{v:0.00}", "Higher = more steering for the same wheel turn."));
                list.Add(Num("Steering linearity", Settings.SteerLinearity, 0.5f, 3f, 0.1f, v => $"{v:0.0}", "1.0 = linear. Higher = calmer around center, faster near full lock."));
                list.Add(Num("Steering deadzone", Settings.SteerDeadzone, 0f, 0.2f, 0.005f, Pct, "Small zone around center that counts as straight."));
                list.Add(Bool("Invert steering", Settings.SteerInvert, "Swap left and right."));
                list.Add(Bool("Game reads the wheel too", GameWheel.GameReadsWheel, "Since the Winter Update the game has wheel input of its own. Off = the mod switches it off for your wheel, so buttons and pedals don't act twice. On = both read the wheel."));
                list.Add(Num("Throttle deadzone", Settings.ThrottleDeadzone, 0f, 0.3f, 0.01f, Pct, "Pedal travel ignored at the top."));
                list.Add(Num("Throttle full at", Settings.ThrottleFullAt, 0.5f, 1f, 0.01f, Pct, "Pedal position that already counts as 100%."));
                list.Add(Num("Brake deadzone", Settings.BrakeDeadzone, 0f, 0.3f, 0.01f, Pct, "Pedal travel ignored at the top."));
                list.Add(Num("Brake full at", Settings.BrakeFullAt, 0.5f, 1f, 0.01f, Pct, "Pedal position that already counts as 100% (lower = less force needed for full braking)."));
                break;

            case Page.Clutch:
                list.Add(new Item
                {
                    Label = "Clutch", Help = "Real = you work the clutch, the engine can stall. Torque converter = the game's own clutch: slips like an automatic (a bit like a CVT), fast, never stalls.",
                    Value = () => CarPhysics.Mode.Value == ClutchMode.Real ? "Real" : "Torque converter",
                    Change = _ => CarPhysics.Mode.Value = CarPhysics.Mode.Value == ClutchMode.Real ? ClutchMode.TorqueConverter : ClutchMode.Real,
                });
                list.Add(Choice("Clutch bite", CarPhysics.Bite, "Real clutch only. Sharp = grabs right at the top, like a new clutch. Smooth = takes over gradually."));
                list.Add(Bool("Stalling", CarPhysics.Stalling, "Real clutch only. Stop in gear or drop the clutch and the engine dies; restart with ignition."));
                list.Add(Num("Clutch deadzone", Settings.ClutchDeadzone, 0f, 0.3f, 0.01f, Pct, "Pedal travel ignored at the top."));
                list.Add(Num("Clutch full at", Settings.ClutchFullAt, 0.5f, 1f, 0.01f, Pct, "Pedal position that already counts as fully pressed."));
                list.Add(Bool("H-shifter", Shifter.Enabled, "Use the H-pattern shifter (set it up in Setup tools). Off = paddles / shift buttons only."));
                list.Add(Choice("Range as gears", Shifter.RangeAsGears,
                    "Auto: cars with 2 gears become a 4-speed on the shifter: 1 = 1st low, 2 = 2nd low, 3 = 1st high, 4 = 2nd high, R = reverse low. Off: range stays on its own button."));
                list.Add(Bool("Clutch to shift", Shifter.ClutchRequired,
                    "H-shifter: a gear only goes in with the clutch pressed. Without it the gear grinds (a buzz in the wheel) and the car stays in neutral until you press the clutch. Needs a clutch pedal; not while the engine is off."));
                list.Add(Num("Clutch needed", Shifter.ClutchToShift, 0.1f, 1f, 0.05f, Pct, "With Clutch to shift: how far the clutch pedal must be down for a gear to go in."));
                list.Add(Num("Grind buzz", Shifter.GrindBuzz, 0f, 1f, 0.1f, v => v <= 0f ? "Off" : Pct(v), "With Clutch to shift: how hard the wheel buzzes when a gear grinds (Off = no buzz)."));
                list.Add(Num("Grind buzz length", Shifter.GrindBuzzLength, 0.1f, 1.1f, 0.1f, v => v > 1.05f ? "While in gear" : $"{v:0.0} s",
                    "With Clutch to shift: how long the wheel buzzes when a gear grinds. While in gear = as long as the lever sits in the gear without the clutch."));
                list.Add(new Item
                {
                    Label = "After a grind", Repeat = false,
                    Value = () => Shifter.GrindResult.Value == AfterGrind.StayInGear ? "Stay in old gear" : "Neutral",
                    Change = _ =>
                    {
                        Shifter.GrindResult.Value = Shifter.GrindResult.Value == AfterGrind.StayInGear ? AfterGrind.Neutral : AfterGrind.StayInGear;
                        Plugin.Info($"menu: After a grind {Shifter.GrindResult.Value}");
                    },
                    Help = "With Clutch to shift, when a gear grinds: Neutral = the car is in neutral. Stay in old gear = the gear you came from stays in. Press the clutch to get the new gear in.",
                });
                list.Add(new Item
                {
                    Label = "Status",
                    Value = () => (Shifter.Active != null ? $"shifter: {Shifter.Active.Name}" : "no shifter") + ", " +
                                  (Devices.Active?.Clutch == null ? "no clutch pedal" : !CarPhysics.ClutchSeen ? "clutch not pressed yet" :
                                   CarPhysics.RealClutchActive ? "real clutch on" : "torque converter"),
                    Help = "The real clutch starts after the clutch pedal has been pressed once this session, so players without a clutch pedal are never affected.",
                });
                break;

            case Page.Camera:
                list.Add(Bool("Smart camera", SmartCamera.Enabled, "Off = the game's own camera (the camera buttons then work as before)."));
                list.Add(new Item
                {
                    Label = "Your side", Value = () => SmartCamera.SideName,
                    Change = _ => SmartCamera.ToggleSide(),
                    Help = "Which side of the car the camera sits on, on flat ground (the camera-side button does the same). On a mountainside the slope decides.",
                });
                list.Add(Num("Side angle", SmartCamera.SideAngle, 0f, 60f, 5f, v => $"{v:0}°", "How far round to the side it sits when crawling (0 = straight behind). The same on slopes, unless Slope side swing is on. Closer to behind when fast."));
                list.Add(Num("Slope side swing", SmartCamera.SlopeSwing, 0f, 1.5f, 0.1f, v => v <= 0f ? "Off" : Pct(v), "Steep slopes and mountainsides turn it further round to the side, on top of Side angle. Off = the same side angle as on the flat."));
                list.Add(Num("Height", SmartCamera.Height, 0f, 1f, 0.05f, Pct, "Height on the flat: 0 = lowest, 100% = straight down from above. Slopes add to it."));
                list.Add(Num("Highest", SmartCamera.MaxHeight, 0.2f, 1f, 0.05f, Pct, "It doesn't go higher than this (100% = straight down from above), except downhill (below) and to stay out of the ground."));
                list.Add(Num("Downhill extra height", SmartCamera.DownhillExtra, 0f, 0.6f, 0.05f, Pct, "Going downhill it may rise this much above Highest, to look over the car down the slope (0 = Highest is the limit)."));
                list.Add(Num("Uphill lower", SmartCamera.UphillDrop, 0f, 4f, 0.25f, v => v <= 0f ? "Off" : $"{v:0.00} m", "Going uphill it goes this much lower, even below the lowest Height, so you see the climb instead of the car roof and the sky (Off = it doesn't). It only goes as low as the ground allows (Stay above the ground, at least 1 m)."));
                list.Add(Num("Stay above the ground", SmartCamera.GroundClearance, 0f, 3f, 0.25f, v => v <= 0f ? "Off" : $"{v:0.00} m", "The camera, and the line from the car to it, stay at least this far above the ground; it rises above Highest when it has to."));
                list.Add(Num("Distance", SmartCamera.Distance, 0.5f, 2f, 0.05f, v => $"{v:0.00}x",
                    "How far behind: 0.5x = closest, 1x = the game's normal, 2x = farthest. A little closer when crawling or among trees, further when fast or downhill."));
                list.Add(Num("Slope moves", SmartCamera.Strength, 0f, 1.5f, 0.1f, Pct, "How much it moves for slopes, crests, mountainsides and speed (0 = only stays behind you)."));
                list.Add(Num("Speed", SmartCamera.Speed, 0.25f, 3f, 0.25f, v => $"{v:0.00}x", "How quickly it moves to a new view."));
                list.Add(Num("Wait after your moves", SmartCamera.ReturnAfter, 0.5f, 10f, 0.5f, v => $"{v:0.0} s", "After you turn the camera yourself, it waits this long before taking over again."));
                list.Add(Choice("Mountainside", SmartCamera.SideSlope, "Driving along a mountainside: Downhill = it goes to the downhill side, looking back up at the car; Uphill = the uphill side; Off = stays on your side."));
                list.Add(Bool("Back to your side", SmartCamera.SideReturn, "After a mountainside moved it to the other side: back to your side once the ground is flat again for 6 s. Off = it stays where the slope put it."));
                list.Add(Bool("Zoom in when blocked", SmartCamera.ZoomInWhenBlocked, "When trees, rocks or buildings come between the car and the camera, it zooms in until you see the car."));
                list.Add(Bool("Reversing view", SmartCamera.Reverse, "Reversing: it rises a little so you see the ground behind the car (it never swings round)."));
                list.Add(Bool("Reversing: keep your turn", SmartCamera.ReverseKeepsYourTurn, "Reversing: when you turn the camera yourself, it stays that way until you drive forward again."));
                list.Add(Bool("Next reverse: last view", SmartCamera.ReverseRemembers, "On = the next reverse starts with the view you chose last time you reversed. Off = with the normal view."));
                // OTH Cockpit 0.4.4+ (CockpitLink v3): its "look into turns" setting, applied + saved by the cockpit.
                if (CockpitLink.CockpitInstalled && CockpitLink.CockpitIntoTurn >= 0f)
                    list.Add(new Item
                    {
                        Label = "Cockpit: look into turns", Repeat = false,
                        Value = () =>
                        {
                            float v = CockpitLink.CockpitIntoTurnSet >= 0f ? CockpitLink.CockpitIntoTurnSet : CockpitLink.CockpitIntoTurn;
                            return v <= 0f ? "Off" : $"{v:0}°";
                        },
                        Change = dir =>
                        {
                            float v = CockpitLink.CockpitIntoTurnSet >= 0f ? CockpitLink.CockpitIntoTurnSet : CockpitLink.CockpitIntoTurn;
                            float[] steps = { 0f, 10f, 20f, 30f, 45f, 60f };
                            int i = 0;
                            for (int k = 0; k < steps.Length; k++) if (Mathf.Abs(steps[k] - v) < Mathf.Abs(steps[i] - v)) i = k;
                            i = Mathf.Clamp(i + dir, 0, steps.Length - 1);
                            CockpitLink.CockpitIntoTurnSet = steps[i];
                            Plugin.Info($"menu: Cockpit look into turns {steps[i]:0}");
                        },
                        Help = "In the cockpit view (F6) the head turns towards where you steer, this many degrees at full lock. Off = the view stays straight ahead. (Cockpit mod setting; NumPad5 in the cockpit switches it too.)",
                    });
                break;

            case Page.Buttons:
                list.Add(Bool("Show button presses", Buttons.ShowButtonNumbers,
                    $"Top-left: which wheel button you pressed and what it does. Off by default: turn it on to check your buttons work (also {Buttons.DisplayToggleKey.Value} while driving). Needs On-screen messages on."));
                list.Add(Bool("Pedals switch tabs", GameMenus.PedalsSwitchTabs, "In the car selection / customisation menu: throttle = next tab, brake = previous tab."));
                list.Add(Bool("Map opens on the car", GameMenus.MapOpensOnCar, "Opening the map while driving: it opens centred on your car."));
                list.Add(Num("Map D-pad speed", GameMenus.MapDpadSpeed, 0.1f, 1f, 0.05f, Pct, "How fast the D-pad moves the map at first (share of the game's speed); held longer it speeds up to full speed."));
                list.Add(Num("Photo look speed", Buttons.PhotoLookSpeed, 0.5f, 5f, 0.25f, v => $"{v:0.00}x", "Photo mode: how fast the D-pad looks around at first; it speeds up while held."));
                list.Add(Num("Photo zoom speed", Buttons.PhotoZoomSpeed, 0.25f, 4f, 0.25f, v => $"{v:0.00}x", "Photo mode: how fast the zoom buttons zoom; it speeds up while held."));
                foreach (var (name, desc) in Buttons.ActionList)
                {
                    string n = name;
                    list.Add(new Item
                    {
                        Label = desc,
                        Value = () => Devices.Active?.Buttons.TryGetValue(n, out var b) == true ? Devices.Active.Label(b) : "-",
                        Open = () => StartWait(n, desc),
                        Help = "Right arrow, then press the wheel button for this. Delete = no button.",
                    });
                }
                break;
        }
        return list;
    }

    static Item Section(string label, Page p, string help) => new() { Label = label, Value = () => ">", Open = () => Go(p), Help = help };

    static string Pct(float v) => $"{v * 100f:0.#}%";

    static float Step(float v, int dir, float min, float max, float step) =>
        Mathf.Clamp(Mathf.Round(v / step + dir) * step, min, max);

    static Item Num(string label, ConfigEntry<float> e, float min, float max, float step, Func<float, string> fmt, string help) => new()
    {
        Label = label, Help = help, Value = () => fmt(e.Value),
        // Logged, so a test log shows what was set (2026-11-13: "Side angle 0" turned out to be 25 the whole drive).
        Change = dir => { float old = e.Value; e.Value = Step(e.Value, dir, min, max, step); if (e.Value != old) LogNum(label, e.Value); },
    };

    // Held left/right repeats: log the value once it has stayed put for a moment, not every step.
    static string _numLabel;
    static float _numValue, _numLogAt = -1f;
    static void LogNum(string label, float v)
    {
        if (_numLabel != null && _numLabel != label) Plugin.Info($"menu: {_numLabel} {_numValue:0.###}");
        _numLabel = label; _numValue = v; _numLogAt = Time.unscaledTime + 0.6f;
    }
    static void FlushNumLog()
    {
        if (_numLabel == null || Time.unscaledTime < _numLogAt) return;
        Plugin.Info($"menu: {_numLabel} {_numValue:0.###}");
        _numLabel = null;
    }

    static Item Bool(string label, ConfigEntry<bool> e, string help) => new()
    {
        Label = label, Help = help, Value = () => e.Value ? "On" : "Off", Repeat = false,
        Change = _ => { e.Value = !e.Value; Plugin.Info($"menu: {label} {(e.Value ? "on" : "off")}"); },
    };

    static Item Choice<T>(string label, ConfigEntry<T> e, string help) where T : struct, Enum => new()
    {
        Label = label, Help = help, Value = () => e.Value.ToString(), Repeat = false,
        Change = dir =>
        {
            var all = (T[])Enum.GetValues(typeof(T));
            int i = Array.IndexOf(all, e.Value);
            e.Value = all[(i + dir + all.Length) % all.Length];
            Plugin.Info($"menu: {label} {e.Value}");
        },
    };

    // --- button assignment ------------------------------------------------------------------------

    static string _waitAction, _waitDesc;
    static float _waitStart;
    static Dictionary<Guid, bool[]> _waitHeld;

    // While true, wheel buttons do nothing in the game (the next press is being assigned).
    public static bool WaitingForButton => _open && _waitAction != null;

    static void StartWait(string action, string desc)
    {
        _waitAction = action; _waitDesc = desc;
        _waitStart = Time.unscaledTime;
        _waitHeld = new Dictionary<Guid, bool[]>();
        Buttons.ReleaseAll();
    }

    static void WaitForButton(float now)
    {
        if (Pressed(VK_BACK, now, false) || now - _waitStart > 10f) { _waitAction = null; Note("Nothing changed."); return; }
        foreach (var d in Devices.All)
        {
            int n = ButtonRef.PovBase + DInput.PovCount * 4;
            if (!_waitHeld.TryGetValue(d.Info.Instance, out var held))
            {
                // Buttons already held when waiting started (e.g. the D-pad press that chose this line) don't count.
                _waitHeld[d.Info.Instance] = held = new bool[n];
                for (int b = 0; b < n; b++) held[b] = Devices.IsDown(d, b);
                continue;
            }
            for (int b = 0; b < n; b++)
            {
                bool down = Devices.IsDown(d, b);
                if (!down) { held[b] = false; continue; }
                if (held[b]) continue;
                Assign(d, b);
                return;
            }
        }
    }

    static void Assign(DInput.Device d, int button)
    {
        var active = Devices.Active;
        int dev = -1;
        for (int i = 0; i < active.Devices.Count; i++)
            if (ReferenceEquals(Devices.Get(i), d)) dev = i;
        string action = _waitAction, desc = _waitDesc;
        _waitAction = null;
        if (dev < 0) { Note($"'{d.Info.Name}' isn't part of this wheel setup. Add it with Setup tools > full setup."); return; }

        var p = Editable(active);
        var r = new ButtonRef { Device = dev, Button = button };
        string moved = "";
        foreach (var kv in p.Buttons.Where(kv => kv.Key != action && r.Same(kv.Value)).ToList())
        {
            p.Buttons.Remove(kv.Key);
            moved = kv.Key;
        }
        p.Buttons[action] = r;
        SaveSetup(p, $"{desc}: {p.Label(r)}" + (moved.Length > 0 ? $"  (taken away from '{moved}')" : ""));
    }

    static void ClearButton(Item it)
    {
        var entry = Buttons.ActionList.FirstOrDefault(a => a.Description == it.Label);
        if (entry.Name == null || Devices.Active?.Buttons.ContainsKey(entry.Name) != true) return;
        var p = Editable(Devices.Active);
        p.Buttons.Remove(entry.Name);
        SaveSetup(p, $"{entry.Description}: no button");
    }

    // A copy of the active setup to change. A built-in setup becomes the player's own one when saved.
    static WheelProfile Editable(WheelProfile active)
    {
        var p = active.Clone();
        p.FilePath = active.Source == "wizard" ? active.FilePath : null;
        return p;
    }

    static void SaveSetup(WheelProfile p, string what)
    {
        try
        {
            string path = Profiles.Save(p);
            Devices.SetActive(p);
            Plugin.Info($"menu: {what} (saved {path})");
            Note(what);
        }
        catch (Exception e) { Note("Saving failed: " + e.Message); Plugin.Error("menu save: " + e); }
    }

    // --- drawing ----------------------------------------------------------------------------------

    static GUIStyle _title, _row, _rowSel, _value, _valueSel, _help, _foot, _noteStyle;

    public static void OnGUI()
    {
        if (!_open) return;
        if (_title == null)
        {
            _title = new GUIStyle(GUI.skin.label) { fontSize = 24, fontStyle = FontStyle.Bold };
            _title.normal.textColor = new Color(1f, 0.85f, 0.2f);
            _row = new GUIStyle(GUI.skin.label) { fontSize = 19 };
            _row.normal.textColor = new Color(0.9f, 0.9f, 0.9f);
            _rowSel = new GUIStyle(_row) { fontStyle = FontStyle.Bold };
            _rowSel.normal.textColor = new Color(1f, 0.85f, 0.2f);
            _value = new GUIStyle(_row) { alignment = TextAnchor.UpperRight };
            _valueSel = new GUIStyle(_rowSel) { alignment = TextAnchor.UpperRight };
            _help = new GUIStyle(GUI.skin.label) { fontSize = 16, wordWrap = true, fontStyle = FontStyle.Italic };
            _help.normal.textColor = new Color(0.75f, 0.85f, 1f);
            _foot = new GUIStyle(GUI.skin.label) { fontSize = 15, wordWrap = true };
            _foot.normal.textColor = new Color(0.7f, 0.7f, 0.7f);
            _noteStyle = new GUIStyle(_help) { fontStyle = FontStyle.Bold };
            _noteStyle.normal.textColor = new Color(0.6f, 1f, 0.6f);
        }

        var items = Items(_page);
        const float rowH = 29f, w = 600f;
        int maxRows = Mathf.Max(6, Mathf.FloorToInt((Screen.height - 380f) / rowH));
        int first = Mathf.Clamp(_sel - maxRows / 2, 0, Mathf.Max(0, items.Count - maxRows));
        int shown = Mathf.Min(maxRows, items.Count - first);
        float h = 60f + shown * rowH + 150f;
        var r = new Rect(30f, 90f, Mathf.Min(w, Screen.width - 60f), h);
        for (int i = 0; i < 3; i++) GUI.Box(r, "");

        float x = r.x + 20f, y = r.y + 14f, iw = r.width - 40f;
        string title = _page switch
        {
            Page.Ffb => "Force feedback", Page.Steering => "Steering & pedals", Page.Clutch => "Clutch & shifter",
            Page.Camera => "Camera", Page.Buttons => "Buttons", Page.Remove => "Remove the wheel mod: delete these",
            _ => $"Wheel mod {Plugin.Version}",
        };
        GUI.Label(new Rect(x, y, iw, 34f), title, _title);
        y += 44f;
        for (int i = first; i < first + shown; i++)
        {
            bool sel = i == _sel;
            var it = items[i];
            // A line without a value (file paths on the Remove page) gets the whole width.
            GUI.Label(new Rect(x, y, it.Value == null ? iw : iw * 0.62f, rowH), (sel ? "> " : "   ") + it.Label, sel ? _rowSel : _row);
            string v = it.Value?.Invoke() ?? "";
            if (sel && it.Change != null) v = $"<  {v}  >";
            GUI.Label(new Rect(x + iw * 0.5f, y, iw * 0.5f, rowH), v, sel ? _valueSel : _value);
            y += rowH;
        }
        if (first + shown < items.Count) GUI.Label(new Rect(x, y - 6f, iw, 20f), "   ...", _foot);
        y += 10f;

        if (_waitAction != null)
            GUI.Label(new Rect(x, y, iw, 60f), $"Press the wheel button for: {_waitDesc}\n(Backspace = cancel)", _noteStyle);
        else if (Time.unscaledTime < _noteUntil)
            GUI.Label(new Rect(x, y, iw, 60f), _note, _noteStyle);
        else
            GUI.Label(new Rect(x, y, iw, 60f), items[Mathf.Clamp(_sel, 0, items.Count - 1)].Help, _help);
        GUI.Label(new Rect(x, r.yMax - 52f, iw, 48f),
            $"↑↓ choose   ←→ change   → open   Backspace back   {Settings.SetupKey.Value} close\nThe wheel's D-pad works too. Changes are saved at once.", _foot);
    }
}
