namespace OthWheel;

public enum GearPress { None, Up, Down }

// Gets the car into an exact gear with the game's shift buttons: its input has no field for a gear, only
// GearUp / GearDown, and each new press moves the car one step along R (-1), 1, 2, ...
internal sealed class GearStepper
{
    // Co-op guests see the car's gear change only after a round trip to the host. Pressing again before that
    // would shift past the wanted gear.
    const float AnswerTimeout = 0.5f;

    GearPress _pressed;
    int _gearAtPress;
    float _pressedAt;

    // Once per input tick. The game only counts a press after a release, so None always comes between two presses.
    public GearPress Next(int carGear, int wantedGear, float now)
    {
        if (_pressed != GearPress.None)
        {
            bool answered = carGear != _gearAtPress || now - _pressedAt >= AnswerTimeout;
            if (answered) _pressed = GearPress.None;
            return _pressed;
        }
        if (carGear == wantedGear) return GearPress.None;
        _pressed = wantedGear > carGear ? GearPress.Up : GearPress.Down;
        _gearAtPress = carGear;
        _pressedAt = now;
        return _pressed;
    }

    public void Reset() => _pressed = GearPress.None;
}
