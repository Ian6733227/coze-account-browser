using Microsoft.Web.WebView2.WinForms;
using Microsoft.Web.WebView2.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class HelpForm : Form
{
    private readonly WebView2 _web = new() { Dock = DockStyle.Fill };
    private readonly string _page = Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html");

    public HelpForm(string dataRoot)
    {
        Text = "使用帮助";
        Width = 900;
        Height = 700;
        StartPosition = FormStartPosition.CenterParent;
        Controls.Add(_web);
        Shown += async (_, _) =>
        {
            try
            {
                var environment = await CoreWebView2Environment.CreateAsync(null, Path.Combine(dataRoot, "HelpWebView"));
                await _web.EnsureCoreWebView2Async(environment);
                if (File.Exists(_page) && !IsDisposed) _web.CoreWebView2!.Navigate(new Uri(_page).AbsoluteUri);
            }
            catch (Exception error) { if (!IsDisposed) Text = "使用帮助 · " + error.Message; }
        };
    }

    internal async Task<bool> HasLoadedTutorialHelpAsync()
    {
        if (_web.Source?.LocalPath != _page || _web.CoreWebView2 is not { } view) return false;
        var answer = await view.ExecuteScriptAsync(
            "document.title.includes('使用帮助') && document.querySelector('video')?.getAttribute('src') === 'tutorial.mp4'");
        return answer == "true";
    }
}
