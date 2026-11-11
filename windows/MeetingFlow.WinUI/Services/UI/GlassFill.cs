namespace MeetingFlow.WinUI.Services;

/// <summary>
/// White alpha at the top, middle and bottom of a glass capsule's fill: a highlight above, the old flat fill in the
/// middle, a little depth below (macOS: the Start Meeting recipe, light from above). Hover brightens every stop.
/// </summary>
public static class GlassFill
{
    public static byte[] Alphas(bool dark, bool hovered) => (dark, hovered) switch
    {
        (true, false) => [56, 30, 18],
        (true, true) => [82, 51, 38],
        (false, false) => [235, 204, 178],
        (false, true) => [255, 240, 224],
    };
}
