using System;
using System.Collections.Generic;

namespace Base32Key
{
    /// <summary>
    /// Ready-made template definitions, the same as the npm package's presets. Each call
    /// returns a new definition, so change it as needed (set <see cref="TemplateDefinition.Prefix"/>
    /// or <see cref="TemplateDefinition.Encrypt"/>) before creating the <see cref="KeyTemplate"/>.
    /// </summary>
    public static class KeyTemplatePresets
    {
        /// <summary>Template 1: campaign, expires, amount (multiples of 1000) and serial, in 6 groups.</summary>
        public static TemplateDefinition Voucher() => new TemplateDefinition
        {
            Id = 1,
            Expires = "expires",
            Fields =
            {
                new TemplateField { Name = "campaign", Type = "uint", Bits = 12 },
                new TemplateField { Name = "expires", Type = "date" },
                new TemplateField { Name = "amount", Type = "uint", Bits = 16, Unit = 1000 },
                new TemplateField { Name = "serial", Type = "uint", Bits = 20 },
            },
        };

        /// <summary>Template 2: product, expires and serial, in 6 groups.</summary>
        public static TemplateDefinition Activation() => new TemplateDefinition
        {
            Id = 2,
            Expires = "expires",
            Fields =
            {
                new TemplateField { Name = "product", Type = "uint", Bits = 16 },
                new TemplateField { Name = "expires", Type = "date" },
                new TemplateField { Name = "serial", Type = "uint", Bits = 24 },
            },
        };

        /// <summary>Template 3: member (32 bits) and tier (standard, silver, gold, platinum), in 5 groups.</summary>
        public static TemplateDefinition Member() => new TemplateDefinition
        {
            Id = 3,
            Fields =
            {
                new TemplateField { Name = "member", Type = "uint", Bits = 32 },
                new TemplateField { Name = "tier", Type = "enum", Values = new List<string> { "standard", "silver", "gold", "platinum" } },
            },
        };

        /// <summary>The presets by name: <c>voucher</c>, <c>activation</c> and <c>member</c>.</summary>
        public static IReadOnlyDictionary<string, Func<TemplateDefinition>> ByName { get; } =
            new Dictionary<string, Func<TemplateDefinition>>(StringComparer.Ordinal)
            {
                ["activation"] = Activation,
                ["member"] = Member,
                ["voucher"] = Voucher,
            };
    }
}
