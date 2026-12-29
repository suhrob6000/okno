// Маленький JSON вместо библиотеки .NET: та вместе с собой загружает System.Web и задерживает вход в Windows.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

static class Json
{
    // Числа приходят как int, long или double, списки — как List<object>.
    public static Dictionary<string, object> Read(string text) { return (Dictionary<string, object>)Value(text); }
    public static object Value(string text)
    {
        int at = 0;
        object value = Next(text, ref at, 0);
        Skip(text, ref at);
        if (at != text.Length) throw new FormatException("JSON: " + at);
        return value;
    }
    static void Skip(string s, ref int i) { while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++; }
    static char Look(string s, int i) { if (i >= s.Length) throw new FormatException("JSON: конец"); return s[i]; }
    static object Next(string s, ref int i, int depth)
    {
        if (depth > 100) throw new FormatException("JSON: глубина");
        Skip(s, ref i);
        char c = Look(s, i);
        if (c == '"') return Text(s, ref i);
        if (c == '{')
        {
            var map = new Dictionary<string, object>();
            i++; Skip(s, ref i);
            if (Look(s, i) == '}') { i++; return map; }
            while (true)
            {
                Skip(s, ref i);
                string key = Text(s, ref i);
                Skip(s, ref i);
                if (Look(s, i++) != ':') throw new FormatException("JSON: " + i);
                map[key] = Next(s, ref i, depth + 1);
                Skip(s, ref i);
                c = Look(s, i++);
                if (c == '}') return map;
                if (c != ',') throw new FormatException("JSON: " + i);
            }
        }
        if (c == '[')
        {
            var list = new List<object>();
            i++; Skip(s, ref i);
            if (Look(s, i) == ']') { i++; return list; }
            while (true)
            {
                list.Add(Next(s, ref i, depth + 1));
                Skip(s, ref i);
                c = Look(s, i++);
                if (c == ']') return list;
                if (c != ',') throw new FormatException("JSON: " + i);
            }
        }
        if (string.CompareOrdinal(s, i, "true", 0, 4) == 0) { i += 4; return true; }
        if (string.CompareOrdinal(s, i, "false", 0, 5) == 0) { i += 5; return false; }
        if (string.CompareOrdinal(s, i, "null", 0, 4) == 0) { i += 4; return null; }
        int from = i;
        while (i < s.Length && (char.IsDigit(s[i]) || s[i] == '-' || s[i] == '+' || s[i] == '.' || s[i] == 'e' || s[i] == 'E')) i++;
        string number = s.Substring(from, i - from);
        int small; long big;
        if (int.TryParse(number, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out small)) return small;
        if (long.TryParse(number, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out big)) return big;
        return double.Parse(number, NumberStyles.Float, CultureInfo.InvariantCulture);
    }
    static string Text(string s, ref int i)
    {
        if (Look(s, i) != '"') throw new FormatException("JSON: " + i);
        int from = ++i;
        while (Look(s, i) != '"' && s[i] != '\\') i++;
        if (s[i] == '"') return s.Substring(from, i++ - from);
        var text = new StringBuilder(s, from, i - from, Math.Max(16, i - from + 64));
        while (true)
        {
            char c = Look(s, i++);
            if (c == '"') return text.ToString();
            if (c != '\\') { text.Append(c); continue; }
            c = Look(s, i++);
            switch (c)
            {
                case 'n': text.Append('\n'); break;
                case 'r': text.Append('\r'); break;
                case 't': text.Append('\t'); break;
                case 'b': text.Append('\b'); break;
                case 'f': text.Append('\f'); break;
                case 'u':
                    if (i + 4 > s.Length) throw new FormatException("JSON: конец");
                    text.Append((char)int.Parse(s.Substring(i, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture));
                    i += 4;
                    break;
                default: text.Append(c); break;   // \" \\ \/
            }
        }
    }

    public static string Write(object value)
    {
        var text = new StringBuilder();
        Write(text, value);
        return text.ToString();
    }
    static void Write(StringBuilder o, object value)
    {
        if (value == null) { o.Append("null"); return; }
        var word = value as string;
        if (word != null) { Quote(o, word); return; }
        if (value is bool) { o.Append((bool)value ? "true" : "false"); return; }
        var map = value as IDictionary;
        if (map != null)
        {
            string comma = "{";
            foreach (DictionaryEntry pair in map) { o.Append(comma); Quote(o, (string)pair.Key); o.Append(':'); Write(o, pair.Value); comma = ","; }
            o.Append(comma == "{" ? "{}" : "}");
            return;
        }
        var list = value as IEnumerable;
        if (list != null)
        {
            string comma = "[";
            foreach (object item in list) { o.Append(comma); Write(o, item); comma = ","; }
            o.Append(comma == "[" ? "[]" : "]");
            return;
        }
        if (value is double || value is float)
        {
            double number = Convert.ToDouble(value);
            o.Append(double.IsNaN(number) || double.IsInfinity(number) ? "0" : number.ToString("R", CultureInfo.InvariantCulture));
            return;
        }
        if (value is int || value is long || value is uint || value is ulong || value is short || value is ushort || value is byte || value is decimal)
        { o.Append(Convert.ToString(value, CultureInfo.InvariantCulture)); return; }
        throw new ArgumentException("JSON: " + value.GetType());
    }
    static void Quote(StringBuilder o, string s)
    {
        o.Append('"');
        foreach (char c in s)
        {
            if (c == '"' || c == '\\') o.Append('\\').Append(c);
            else if (c == '\n') o.Append("\\n");
            else if (c == '\r') o.Append("\\r");
            else if (c == '\t') o.Append("\\t");
            // Непарные половинки символов в UTF-8 не записать, поэтому их тоже кодом.
            else if (c < 32 || c == '\u2028' || c == '\u2029' || char.IsSurrogate(c)) o.Append("\\u").Append(((int)c).ToString("x4"));
            else o.Append(c);
        }
        o.Append('"');
    }
}
