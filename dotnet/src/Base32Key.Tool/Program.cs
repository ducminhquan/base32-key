using System;

namespace Base32Key.Tool
{
    internal static class Program
    {
        private static int Main(string[] args)
        {
            var stdin = Console.IsInputRedirected ? Console.In : null;
            return new Cli(stdin, Console.Out, Console.Error, Environment.GetEnvironmentVariable).Run(args);
        }
    }
}
