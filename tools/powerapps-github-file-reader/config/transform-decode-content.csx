// Power Apps GitHub File Reader - custom connector response transform.
//
// WHAT IT DOES
// The GitHub "Get repository content" endpoint returns the file BASE64-ENCODED in the
// "content" field. This script runs on the connector response, decodes that base64 into
// readable UTF-8 text, and adds it as a new "decodedContent" field alongside the raw
// response. Without this, every caller gets back base64 and has to decode it themselves.
//
// HOW TO INSTALL (Power Platform custom connector)
//   1. Open the connector -> Code tab.
//   2. Paste this file (or Upload it; .cs or .csx only).
//   3. Toggle Code Enabled.
//   4. In "Select actions and triggers", choose ReadGitHubFile (or leave blank to apply to
//      all operations).
//
// REQUIREMENTS (per Microsoft Learn - learn.microsoft.com/connectors/custom-connectors/write-code)
//   - The class MUST be named "Script" and MUST implement "ScriptBase".
//   - It must implement ExecuteAsync().
//   - Target framework: .NET Standard 2.0. Only a limited set of namespaces is supported.
//   - Max execution time: 5 seconds. Max file size: 1 MB.
//   - The code editor only does syntax highlighting - test locally before relying on it.
//
// NOTE: when code is enabled it takes precedence over the codeless definition for the
// selected operations. This script forwards the request to GitHub unchanged
// (Context.SendAsync) and only transforms the response, so the GET still hits api.github.com.

using System;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading.Tasks;
using Newtonsoft.Json.Linq;

public class Script : ScriptBase
{
    public override async Task<HttpResponseMessage> ExecuteAsync()
    {
        // Forward the incoming request to GitHub unchanged.
        var response = await Context.SendAsync(Context.Request, CancellationToken);

        var json = await response.Content.ReadAsStringAsync();

        var obj = JObject.Parse(json);

        // GitHub returns file contents base64-encoded in the "content" field.
        if (obj["content"] != null)
        {
            try
            {
                var base64 = obj["content"].ToString()
                    .Replace("\n", "")
                    .Replace("\r", "");

                var decodedBytes = Convert.FromBase64String(base64);
                var decodedText = Encoding.UTF8.GetString(decodedBytes);

                obj["decodedContent"] = decodedText;
            }
            catch
            {
                // Non-text or non-base64 payloads: leave decodedContent empty rather than fail.
                obj["decodedContent"] = "";
            }
        }

        var result = new HttpResponseMessage(response.StatusCode);
        result.Content = CreateJsonContent(obj.ToString());

        return result;
    }
}
