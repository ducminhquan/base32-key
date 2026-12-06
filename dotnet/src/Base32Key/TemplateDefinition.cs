using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace Base32Key
{
    /// <summary>
    /// One field of a key template, in the same JSON as the npm package:
    /// <c>{ "name": "amount", "type": "uint", "bits": 16, "unit": 1000 }</c>.
    /// </summary>
    public sealed class TemplateField
    {
        /// <summary>The field name, an identifier.</summary>
        [JsonPropertyName("name")]
        public string Name { get; set; } = "";

        /// <summary><c>"uint"</c>, <c>"date"</c>, <c>"enum"</c> or <c>"bool"</c>.</summary>
        [JsonPropertyName("type")]
        public string Type { get; set; } = "";

        /// <summary>
        /// The width of a <c>uint</c> (1 to 48) or a <c>date</c> (8 to 24, default 16, which
        /// reaches 2199-06-06).
        /// </summary>
        [JsonPropertyName("bits")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public int? Bits { get; set; }

        /// <summary><c>uint</c> only: values are multiples of the unit and stored divided by it (default 1).</summary>
        [JsonPropertyName("unit")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public ulong? Unit { get; set; }

        /// <summary><c>enum</c> only: 2 to 256 distinct names.</summary>
        [JsonPropertyName("values")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public List<string>? Values { get; set; }

        internal TemplateField Copy() => new TemplateField
        {
            Name = Name,
            Type = Type,
            Bits = Bits,
            Unit = Unit,
            Values = Values is null ? null : new List<string>(Values),
        };
    }

    /// <summary>
    /// Describes a kind of key, in the same JSON as <c>defineKeyTemplate</c> in the npm
    /// package (see SPEC.md, "Key templates").
    /// </summary>
    public sealed class TemplateDefinition
    {
        /// <summary>Tells templates apart, 0 to 255.</summary>
        [JsonPropertyName("id")]
        public int Id { get; set; }

        /// <summary>The fields, at most 256 bits in all.</summary>
        [JsonPropertyName("fields")]
        public List<TemplateField> Fields { get; set; } = new List<TemplateField>();

        /// <summary>Names a date field: <see cref="KeyTemplate.Verify(string, byte[], System.DateTime?, bool)"/> rejects the key after that date.</summary>
        [JsonPropertyName("expires")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? Expires { get; set; }

        /// <summary>The signature length, 4 to 32; <c>null</c> means 5. 0 means no signature, which needs <see cref="Encrypt"/>.</summary>
        [JsonPropertyName("tagBytes")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public int? TagBytes { get; set; }

        /// <summary>Scrambles the fields with the secret, so serial numbers and amounts cannot be read or counted from the key.</summary>
        [JsonPropertyName("encrypt")]
        public bool Encrypt { get; set; }

        /// <summary>Letters and digits put in front of the key.</summary>
        [JsonPropertyName("prefix")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? Prefix { get; set; }

        /// <summary><c>"upper"</c> (default) or <c>"lower"</c>.</summary>
        [JsonPropertyName("case")]
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? Case { get; set; }

        /// <summary>Returns a deep copy, to change a preset without changing the original.</summary>
        public TemplateDefinition Copy()
        {
            var copy = (TemplateDefinition)MemberwiseClone();
            copy.Fields = Fields.ConvertAll(f => f.Copy());
            return copy;
        }
    }

    [JsonSerializable(typeof(TemplateDefinition))]
    [JsonSourceGenerationOptions(ReadCommentHandling = System.Text.Json.JsonCommentHandling.Skip, AllowTrailingCommas = true)]
    internal sealed partial class TemplateJsonContext : JsonSerializerContext
    {
    }
}
