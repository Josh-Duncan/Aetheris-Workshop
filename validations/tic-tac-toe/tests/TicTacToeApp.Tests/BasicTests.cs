using Xunit;

namespace TicTacToeApp.Tests;

/// <summary>
/// Contains a basic test-project execution check.
/// </summary>
public class BasicTests
{
    /// <summary>
    /// Verifies that the test runner can execute a passing test.
    /// </summary>
    [Fact]
    public void TestThatBuilds()
    {
        // This test just verifies the test project builds
        Assert.True(true);
    }
}