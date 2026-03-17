using System;
using System.Threading.Tasks;
using System.Windows;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.Tests;

/// <summary>
/// Integration tests for WindowStealthManager retry logic and error handling.
/// 
/// These tests verify:
/// 1. Stealth mode applies successfully without throwing exceptions
/// 2. Apply() method is non-blocking and fire-and-forget
/// 3. ApplyToAll() gracefully handles edge cases (null Application, etc.)
/// 4. Stealth application works on various window types
/// </summary>
[TestClass]
public class WindowStealthManagerTests
{
    [TestMethod]
    public void WindowStealthManager_Apply_Enable_DoesNotThrow()
    {
        // Verify that Apply() with enabled=true doesn't throw
        var window = new Window();
        try
        {
            WindowStealthManager.Apply(window, enabled: true);
            Assert.IsTrue(true, "Apply(true) completed without throwing");
        }
        catch (Exception ex)
        {
            Assert.Fail($"Apply(true) threw exception: {ex.Message}");
        }
        finally
        {
            window?.Close();
        }
    }

    [TestMethod]
    public void WindowStealthManager_Apply_Disable_DoesNotThrow()
    {
        // Verify that Apply() with enabled=false doesn't throw
        var window = new Window();
        try
        {
            WindowStealthManager.Apply(window, enabled: false);
            Assert.IsTrue(true, "Apply(false) completed without throwing");
        }
        catch (Exception ex)
        {
            Assert.Fail($"Apply(false) threw exception: {ex.Message}");
        }
        finally
        {
            window?.Close();
        }
    }

    [TestMethod]
    public void WindowStealthManager_Apply_IsNonBlocking()
    {
        // Verify that Apply() returns immediately (fire-and-forget)
        var window = new Window();
        var startTime = DateTime.Now;
        try
        {
            WindowStealthManager.Apply(window, true);
            var elapsed = DateTime.Now - startTime;
            
            // Should complete very quickly (within 10ms) since it's non-blocking
            Assert.IsTrue(elapsed.TotalMilliseconds < 10, 
                $"Apply() should be non-blocking and return immediately. Took {elapsed.TotalMilliseconds}ms");
        }
        finally
        {
            window?.Close();
        }
    }

    [TestMethod]
    public void WindowStealthManager_Apply_HandlesClosedWindow()
    {
        // Verify that applying stealth to a closed/disposed window is handled gracefully
        var window = new Window();
        window.Close();
        
        try
        {
            // Should not throw - handles the error internally
            WindowStealthManager.Apply(window, true);
            WindowStealthManager.Apply(window, false);
            Assert.IsTrue(true, "Apply() handled closed window gracefully");
        }
        catch (Exception ex)
        {
            Assert.Fail($"Apply() should handle closed window gracefully, but threw: {ex.Message}");
        }
    }

    [TestMethod]
    public void WindowStealthManager_Apply_MultipleWindowsSequentially()
    {
        // Verify that stealth can be applied to multiple windows in sequence
        var window1 = new Window();
        var window2 = new Window();
        try
        {
            WindowStealthManager.Apply(window1, true);
            WindowStealthManager.Apply(window2, true);
            WindowStealthManager.Apply(window1, false);
            WindowStealthManager.Apply(window2, false);
            Assert.IsTrue(true, "Applied stealth to multiple windows successfully");
        }
        catch (Exception ex)
        {
            Assert.Fail($"Failed to apply stealth to multiple windows: {ex.Message}");
        }
        finally
        {
            window1?.Close();
            window2?.Close();
        }
    }

    [TestMethod]
    public void WindowStealthManager_ApplyToAll_DoesNotThrowWhenNoApplication()
    {
        // Test that ApplyToAll gracefully handles when Application.Current is null
        try
        {
            WindowStealthManager.ApplyToAll();
            Assert.IsTrue(true, "ApplyToAll() handled null Application gracefully");
        }
        catch (NullReferenceException ex)
        {
            Assert.Fail($"ApplyToAll() should handle null Application gracefully, but threw: {ex.Message}");
        }
    }

    [TestMethod]
    public async Task WindowStealthManager_ApplyAsync_CompletesSuccessfully()
    {
        // Verify that ApplyAsync returns a valid Task that completes
        var window = new Window();
        try
        {
            Task<bool> result = WindowStealthManager.ApplyAsync(window, true);
            Assert.IsNotNull(result, "ApplyAsync should return a Task");
            
            // Task should complete within reasonable time
            var completedTask = await Task.WhenAny(
                result,
                Task.Delay(10000)  // 10 second timeout
            );
            
            Assert.AreEqual(result, completedTask, 
                "ApplyAsync task should complete within 10 seconds");
        }
        finally
        {
            window?.Close();
        }
    }
}
