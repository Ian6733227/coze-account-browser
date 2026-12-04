using Microsoft.Web.WebView2.WinForms;

namespace Zhijinhua.NativeCompare.App;

internal sealed class HelpForm : Form
{
    public HelpForm()
    {
        Text = "使用帮助";
        Width = 900;
        Height = 700;
        StartPosition = FormStartPosition.CenterParent;
        var web = new WebView2 { Dock = DockStyle.Fill };
        Controls.Add(web);
        Shown += async (_, _) =>
        {
            await web.EnsureCoreWebView2Async();
            var path = Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html");
            if (File.Exists(path)) web.CoreWebView2!.Navigate($"file:///{path.Replace('\\', '/')}");
        };
    }
}