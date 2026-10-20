using Microsoft.UI.Input;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

// A UIElement's cursor is a protected member, so elements that need a pointer shape (resize
// handles) derive from the panel they would have used and set their own.

/// <summary>A <see cref="Grid"/> that shows the given system cursor while the pointer is over it.</summary>
public sealed partial class CursorGrid : Grid
{
    public InputSystemCursorShape CursorShape
    {
        get;
        set { field = value; ProtectedCursor = InputSystemCursor.Create(value); }
    } = InputSystemCursorShape.Arrow;
}

/// <summary>A <see cref="Canvas"/> that shows the given system cursor while the pointer is over it.</summary>
public sealed partial class CursorCanvas : Canvas
{
    public InputSystemCursorShape CursorShape
    {
        get;
        set { field = value; ProtectedCursor = InputSystemCursor.Create(value); }
    } = InputSystemCursorShape.Arrow;
}
