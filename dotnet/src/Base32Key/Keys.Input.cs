using System;
using System.Collections.Generic;
using System.Linq;

namespace Base32Key
{
    public static partial class Keys
    {
        /// <summary>
        /// Formats raw user input as a key: drops whitespace, applies the letter case and
        /// puts hyphens between groups. Partial input is fine, and characters outside the
        /// alphabet are kept so that <see cref="Validate"/> can flag them. With
        /// <see cref="KeyOptions.Groups"/>, input beyond that many groups is dropped.
        /// <see cref="KeyCase.Auto"/> formats as uppercase. The same as <c>formatInput</c>
        /// in the npm package.
        /// </summary>
        public static string FormatInput(string raw, KeyOptions? options = null)
        {
            if (raw is null)
            {
                throw new ArgumentNullException(nameof(raw));
            }
            var o = KeyOptions.Resolve(options);
            o.Normalize = true;
            if (o.Case == KeyCase.Auto)
            {
                o.Case = KeyCase.Upper;
            }
            var rest = raw;
            var p = o.Prefix;
            if (p.Length > 0)
            {
                var cleaned = RemoveSeparators(raw).ToUpperInvariant();
                if (p.ToUpperInvariant().StartsWith(cleaned, StringComparison.Ordinal))
                {
                    return cleaned; // still typing the prefix
                }
                rest = StripPrefix(raw, o) ?? raw;
            }
            var groups = SplitKey(rest, o);
            if (o.Groups > 0 && o.Grouped && groups.Count > o.Groups)
            {
                groups = groups.Take(o.Groups).ToList();
            }
            return AddPrefix(string.Join(o.Grouped ? "-" : "", groups), p);
        }

        // What a character may have been meant as. Same table as the npm package.
        private static readonly Dictionary<string, string> Lookalikes = new Dictionary<string, string>
        {
            ["2"] = "Zz",
            ["Z"] = "2",
            ["5"] = "Ss",
            ["S"] = "5",
            ["8"] = "B",
            ["B"] = "8",
            ["6"] = "Gb",
            ["G"] = "6C",
            ["C"] = "G",
            ["U"] = "VY",
            ["V"] = "UY",
            ["Y"] = "VU",
            ["M"] = "N",
            ["N"] = "M",
            ["0"] = "DQdq",
            ["O"] = "DQ",
            ["1"] = "LJ7ij",
            ["I"] = "LJ",
            ["z"] = "2",
            ["s"] = "5",
            ["b"] = "6",
            ["g"] = "9q",
            ["q"] = "g9",
            ["9"] = "gq",
            ["u"] = "vy",
            ["v"] = "uy",
            ["y"] = "vu",
            ["m"] = "n",
            ["n"] = "m",
            ["o"] = "dq",
            ["l"] = "ij7",
            ["i"] = "j",
            ["j"] = "i",
        };

        private static List<string> GroupCandidates(string group, string alphabet)
        {
            var result = new List<string>();
            var seen = new HashSet<string>(StringComparer.Ordinal) { group };
            void Add(string candidate)
            {
                if (seen.Add(candidate))
                {
                    result.Add(candidate);
                }
            }
            var chars = CodePoints(group);
            // Two neighbouring characters typed in the wrong order.
            for (var i = 0; i + 1 < chars.Count; i++)
            {
                var s = new List<string>(chars);
                (s[i], s[i + 1]) = (s[i + 1], s[i]);
                Add(string.Concat(s));
            }
            // A character misread as a look-alike.
            for (var i = 0; i < chars.Count; i++)
            {
                if (!Lookalikes.TryGetValue(chars[i], out var options))
                {
                    continue;
                }
                foreach (var c in options)
                {
                    if (alphabet.IndexOf(c) >= 0)
                    {
                        var s = new List<string>(chars) { [i] = c.ToString() };
                        Add(string.Concat(s));
                    }
                }
            }
            return result;
        }

        /// <summary>
        /// Returns up to <paramref name="limit"/> valid keys close to a mistyped one, for a
        /// "Did you mean" hint. Each invalid group is repaired by swapping two neighbouring
        /// characters or replacing a look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q …). Input is
        /// always normalized. Returns an empty list for a valid key or when nothing close is
        /// found, and gives the same suggestions as <c>suggest</c> in the npm package.
        /// </summary>
        public static IReadOnlyList<string> Suggest(string key, KeyOptions? options = null, int limit = 5)
        {
            if (key is null)
            {
                throw new ArgumentNullException(nameof(key));
            }
            if (limit <= 0)
            {
                limit = 5;
            }
            var o = KeyOptions.Resolve(options);
            o.Normalize = true;
            var cases = o.Case == KeyCase.Auto ? new[] { KeyCase.Upper, KeyCase.Lower } : new[] { o.Case };
            var results = new List<string>();
            var head = o.Prefix.Length > 0 ? o.Prefix + "-" : "";
            var sep = o.Grouped ? "-" : "";
            foreach (var keyCase in cases)
            {
                var opts = o.Clone();
                opts.Case = keyCase;
                var res = Analyze(key, opts);
                if (res.Valid)
                {
                    return Array.Empty<string>();
                }
                if (res.Code == ErrorCodes.InvalidPrefix)
                {
                    continue;
                }
                var formatOpts = opts.Clone();
                formatOpts.Groups = 0;
                var body = FormatInput(key, formatOpts);
                if (body.StartsWith(head, StringComparison.Ordinal))
                {
                    body = body.Substring(head.Length);
                }
                var parts = o.Grouped ? body.Split('-').ToList() : new List<string> { body };
                // Changing characters cannot add or remove groups.
                if (o.Groups > 0 && o.Grouped && parts.Count != o.Groups)
                {
                    continue;
                }
                var single = new KeyOptions { Grouped = o.Grouped, Checked = o.Checked, Case = keyCase };
                var choices = new List<List<string>>();
                foreach (var index in res.InvalidGroups)
                {
                    var valid = GroupCandidates(parts[index], single.Alphabet)
                        .Where(c => Analyze(c, single).Valid)
                        .ToList();
                    if (valid.Count == 0)
                    {
                        choices = null;
                        break;
                    }
                    choices.Add(valid);
                }
                if (choices is null)
                {
                    continue;
                }
                void Combine(int depth, List<string> picked)
                {
                    if (results.Count >= limit)
                    {
                        return;
                    }
                    if (depth == choices.Count)
                    {
                        var fixedParts = new List<string>(parts);
                        for (var k = 0; k < res.InvalidGroups.Count; k++)
                        {
                            fixedParts[res.InvalidGroups[k]] = picked[k];
                        }
                        results.Add(head + string.Join(sep, fixedParts));
                        return;
                    }
                    foreach (var c in choices[depth])
                    {
                        Combine(depth + 1, new List<string>(picked) { c });
                    }
                }
                Combine(0, new List<string>());
            }
            return results.AsReadOnly();
        }
    }
}
