using Microsoft.Web.WebView2.WinForms;
using Microsoft.Web.WebView2.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class HelpForm : Form
{
    public HelpForm(string dataRoot)
    {
        Text = "使用帮助";
        Width = 900;
        Height = 700;
        StartPosition = FormStartPosition.CenterParent;
        var web = new WebView2 { Dock = DockStyle.Fill };
        Controls.Add(web);
        Shown += async (_, _) =>
        {
            var environment = await CoreWebView2Environment.CreateAsync(null, Path.Combine(dataRoot, "HelpWebView"));
            await web.EnsureCoreWebView2Async(environment);
            var path = Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html");
            if (File.Exists(path)) web.CoreWebView2!.Navigate($"file:///{path.Replace('\\', '/')}");
        };
    }
}