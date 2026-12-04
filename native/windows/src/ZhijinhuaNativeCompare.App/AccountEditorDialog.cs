using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class AccountEditorDialog : Form
{
    private readonly TextBox _name = new() { Dock = DockStyle.Top };
    private readonly TextBox _note = new() { Dock = DockStyle.Top };
    private readonly CheckBox _useProfile = new() { Text = "使用网页昵称", Dock = DockStyle.Top };
    private readonly ComboBox _avatarMode = new() { Dock = DockStyle.Top, DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly PictureBox _preview = new() { Width = 64, Height = 64, SizeMode = PictureBoxSizeMode.Zoom };
    private readonly Button _pickImage = new() { Text = "选择头像…" };
    private readonly Button _resetAvatar = new() { Text = "恢复同步" };
    private readonly ComboBox _platform = new() { Dock = DockStyle.Top, DropDownStyle = ComboBoxStyle.DropDownList };
    private string? _pickedPath;
    private readonly SharedConfig _config;
    private readonly DataPaths _paths;
    private readonly bool _isAdd;

    public AccountEditorResult? Result { get; private set; }

    public AccountEditorDialog(SharedConfig config, DataPaths paths, AccountRecord? existing, bool isAdd)
    {
        _config = config;
        _paths = paths;
        _isAdd = isAdd;
        Text = isAdd ? "添加账号" : "编辑账号";
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterParent;
        Width = 420;
        Height = 380;
        var ok = new Button { Text = "确定", DialogResult = DialogResult.OK };
        var cancel = new Button { Text = "取消", DialogResult = DialogResult.Cancel };
        AcceptButton = ok;
        CancelButton = cancel;
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 40, FlowDirection = FlowDirection.RightToLeft };
        buttons.Controls.Add(ok);
        buttons.Controls.Add(cancel);
        _avatarMode.Items.AddRange(new object[] { "同步网页头像", "自定义图片", "平台默认" });
        foreach (var (_, label) in UiCatalog.OrderedPlatforms(config)) _platform.Items.Add(label);
        if (existing != null)
        {
            _name.Text = existing.Name;
            _note.Text = existing.Note;
            _useProfile.Checked = existing.UseProfileName;
            _avatarMode.SelectedIndex = existing.AvatarMode switch { "custom" => 1, "default" => 2, _ => 0 };
            var plat = existing.Platform ?? "coze";
            var idx = UiCatalog.OrderedPlatforms(config).ToList().FindIndex(p => p.Id == plat);
            if (idx >= 0) _platform.SelectedIndex = idx;
            LoadPreview(existing);
        }
        else
        {
            _name.Text = "新账号";
            _avatarMode.SelectedIndex = 0;
            _platform.SelectedIndex = 0;
            _preview.Image = AvatarImageHelper.PlatformGlyph("coze", 64);
        }
        if (isAdd) _platform.Enabled = true;
        else _platform.Enabled = false;
        _pickImage.Click += (_, _) =>
        {
            using var dlg = new OpenFileDialog { Filter = "图片|*.png;*.jpg;*.jpeg;*.bmp" };
            if (dlg.ShowDialog(this) != DialogResult.OK) return;
            _pickedPath = dlg.FileName;
            _avatarMode.SelectedIndex = 1;
            using var img = Image.FromFile(_pickedPath);
            _preview.Image = AvatarImageHelper.CropScaleSquare(img, 64);
        };
        _resetAvatar.Click += (_, _) =>
        {
            _pickedPath = null;
            _avatarMode.SelectedIndex = 0;
            if (existing != null) LoadPreview(existing);
        };
        var avatarRow = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 72 };
        avatarRow.Controls.Add(_preview);
        avatarRow.Controls.Add(_pickImage);
        avatarRow.Controls.Add(_resetAvatar);
        Controls.Add(buttons);
        Controls.Add(avatarRow);
        Controls.Add(new Label { Text = "头像", AutoSize = true, Dock = DockStyle.Top });
        Controls.Add(_avatarMode);
        Controls.Add(new Label { Text = "备注", AutoSize = true, Dock = DockStyle.Top });
        Controls.Add(_note);
        Controls.Add(new Label { Text = "名称", AutoSize = true, Dock = DockStyle.Top });
        Controls.Add(_name);
        Controls.Add(_useProfile);
        Controls.Add(new Label { Text = "平台", AutoSize = true, Dock = DockStyle.Top });
        Controls.Add(_platform);
        ok.Click += (_, _) => OnOk(existing);
    }

    private void LoadPreview(AccountRecord account)
    {
        var custom = Path.Combine(AvatarImageHelper.AvatarsDirectory(_paths.Root), account.Id.ToString("D") + ".png");
        if (account.AvatarMode == "custom" && File.Exists(custom))
        {
            using var img = Image.FromFile(custom);
            _preview.Image = AvatarImageHelper.CropScaleSquare(img, 64);
            return;
        }
        _preview.Image = AvatarImageHelper.PlatformGlyph(account.Platform ?? "coze", 64);
    }

    private void OnOk(AccountRecord? existing)
    {
        var platforms = UiCatalog.OrderedPlatforms(_config);
        if (_platform.SelectedIndex < 0 || _name.Text.Trim().Length == 0)
        {
            MessageBox.Show(this, "请填写名称并选择平台。", Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            DialogResult = DialogResult.None;
            return;
        }
        var mode = _avatarMode.SelectedIndex switch { 1 => "custom", 2 => "default", _ => "sync" };
        Result = new AccountEditorResult(
            _name.Text.Trim(),
            _note.Text.Trim(),
            _useProfile.Checked,
            platforms[_platform.SelectedIndex].Id,
            mode,
            _pickedPath);
    }
}

internal sealed record AccountEditorResult(string Name, string Note, bool UseProfileName, string Platform, string AvatarMode, string? PickedImagePath);