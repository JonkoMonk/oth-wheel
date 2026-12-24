using System;
using System.Reflection;
using HarmonyLib;
using UnityEngine.InputSystem;
#if MELON
using Il2Cpp;   // MelonLoader puts the game's namespace-less classes here
#endif

namespace OthWheel;

// The game's own wheel input (new in the Winter Update, December 2026: WheelDevices picks a "main wheel",
// GameInput binds its axes, buttons and menu navigation to it, VehicleInput.GetInputFromWheel drives the car).
//
// The mod reads the same wheel itself (own calibration, button map, shifter, force feedback), so with both
// running every button would act twice and the pedals would count double. While the mod has a setup for the
// connected wheel, the game is therefore told there is no wheel: WheelDevices.FindBestWheel answers "none", and
// the game goes on as with keyboard / controller, which is what the mod has always written its input into.
// Without a setup (or with the mod switched off) the game keeps its own wheel support.
//
// Found by name, so the same code builds against a game without these classes.
internal static class GameWheel
{
    public static ConfigEntry<bool> GameReadsWheel;

    static MethodInfo _refreshRoles;
    static PropertyInfo _mainWheel;
    static bool _hooked, _hiding, _checkedOnce;
    static float _nextTry;
    public static long Hidden;   // how often the game asked for its wheel and got "none"

    public static void Bind(ConfigFile cfg)
    {
        GameReadsWheel = cfg.Bind("General", "GameReadsWheel", false,
            "false = while the mod has a setup for your wheel, the game's own wheel input (new in the Winter Update) is " +
            "switched off for it, so buttons and pedals don't act twice. true = the game reads the wheel too.");
    }

    public static void Install(HarmonyLib.Harmony h)
    {
        try
        {
            var asm = typeof(VehicleInput).Assembly;
            var t = asm.GetType("Il2Cpp.WheelDevices") ?? asm.GetType("WheelDevices");
            if (t == null) { Plugin.Info("this game version has no wheel input of its own"); return; }
            var find = AccessTools.Method(t, "FindBestWheel");
            if (find == null) { Plugin.Warn("not found: WheelDevices.FindBestWheel (game update?), the game may read the wheel too"); return; }
            h.Patch(find, prefix: new HarmonyMethod(typeof(GameWheel), nameof(BeforeFindBestWheel)));
            _refreshRoles = AccessTools.Method(t, "RefreshRoles");
            _mainWheel = AccessTools.Property(t, "MainWheel");
            _hooked = true;
            Plugin.Info("hooked WheelDevices.FindBestWheel (the game's own wheel input)");
        }
        catch (Exception e) { Plugin.Error($"hook failed WheelDevices.FindBestWheel: {e.GetType().Name}: {e.Message}"); }
    }

    static bool ShouldHide => Settings.Enabled.Value && !GameReadsWheel.Value && Devices.Active != null;

    public static bool BeforeFindBestWheel(ref InputDevice __result)
    {
        try { if (!ShouldHide) return true; }
        catch { return true; }
        Hidden++;
        __result = null;
        return false;
    }

    // From StatusBehaviour, every frame. The game only looks for its wheel when devices change, so it is asked
    // to look again whenever our answer changes (a setup became active, the mod or the switch was toggled).
    public static void Update(float now)
    {
        if (!_hooked || _refreshRoles == null || now < _nextTry) return;
        bool hide = ShouldHide;
        if (hide == _hiding && _checkedOnce) return;
        // Not during the first seconds: the game is still setting up its input then.
        if (now < 8f) return;
        _checkedOnce = true;
        bool was = _hiding;
        _hiding = hide;
        if (!hide && !was) return;   // nothing was ever hidden: leave the game alone
        try
        {
            _refreshRoles.Invoke(null, null);
            Plugin.Info(hide
                ? $"the game's own wheel input is off for this wheel, the mod drives it ([General] GameReadsWheel = false); game wheel now: {MainWheelName()}"
                : $"the game's own wheel input is back on; game wheel now: {MainWheelName()}");
        }
        catch (Exception e)
        {
            _nextTry = now + 30f;
            Plugin.ErrorOnce("game wheel refresh", e.InnerException ?? e);
        }
    }

    // For the status log: the wheel the game itself uses right now ("none" while hidden or not recognised).
    public static string MainWheelName()
    {
        if (_mainWheel == null) return "n/a";
        try
        {
            var d = _mainWheel.GetValue(null) as InputDevice;
            return d == null ? "none" : d.displayName ?? d.name ?? "?";
        }
        catch { return "?"; }
    }
}
