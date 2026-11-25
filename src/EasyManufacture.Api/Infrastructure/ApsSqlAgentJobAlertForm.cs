using System.Drawing;
using System.Net.Http;
using System.Windows.Forms;

namespace EasyManufacture.Api.Infrastructure;

/// <summary>配置企业微信机器人，检测 SQL Agent 作业失败并推送。</summary>
internal sealed class ApsSqlAgentJobAlertForm : Form
{
    private readonly TextBox _txtProject;
    private readonly TextBox _txtUrl;
    private readonly NumericUpDown _poll;
    private readonly CheckBox _chkEnabled;

    private ApsSqlAgentJobAlertForm()
    {
        var cfg = ApsSqlAgentJobAlertStore.Load();
        var guessed = GuessProject(cfg);

        Text = "作业告警";
        StartPosition = FormStartPosition.CenterParent;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ClientSize = new Size(540, 300);

        var info = new Label
        {
            AutoSize = false,
            Location = new Point(16, 12),
            Size = new Size(508, 36),
            Text = "检测 SQL 代理作业失败，以及存储过程运行超过 10 分钟仍未结束，推企业微信。"
                   + "项目名取组织表 Dev_Organize 中类型=2 的第一条（可手改）。"
        };

        var lblProject = new Label
        {
            Text = "项目名称：",
            Location = new Point(16, 52),
            AutoSize = true
        };
        _txtProject = new TextBox
        {
            Location = new Point(16, 72),
            Size = new Size(508, 23),
            Text = guessed
        };

        var lblUrl = new Label
        {
            Text = "企业微信机器人地址：",
            Location = new Point(16, 108),
            AutoSize = true
        };
        _txtUrl = new TextBox
        {
            Location = new Point(16, 128),
            Size = new Size(508, 23),
            Text = string.IsNullOrWhiteSpace(cfg.WebhookUrl)
                ? ApsSqlAgentJobAlertConfig.DefaultWebhookUrl
                : cfg.WebhookUrl
        };

        var lblPoll = new Label
        {
            Text = "检测间隔（秒）：",
            Location = new Point(16, 164),
            AutoSize = true
        };
        _poll = new NumericUpDown
        {
            Location = new Point(128, 160),
            Size = new Size(72, 23),
            Minimum = 15,
            Maximum = 3600,
            Value = cfg.PollSeconds is >= 15 and <= 3600 ? cfg.PollSeconds : 60
        };

        _chkEnabled = new CheckBox
        {
            Text = "启用检测并推送",
            Location = new Point(220, 162),
            AutoSize = true,
            // 无配置文件时默认打勾；已有配置则跟保存值走
            Checked = !File.Exists(ApsSqlAgentJobAlertStore.FilePath) || cfg.Enabled
        };

        var btnSave = new Button
        {
            Text = "保存并启用",
            Location = new Point(16, 242),
            Size = new Size(112, 32)
        };
        btnSave.Click += (_, _) => Save(enable: true);

        var btnTest = new Button
        {
            Text = "发送测试",
            Location = new Point(136, 242),
            Size = new Size(100, 32)
        };
        btnTest.Click += async (_, _) => await TestAsync();

        var btnOff = new Button
        {
            Text = "停用",
            Location = new Point(244, 242),
            Size = new Size(88, 32)
        };
        btnOff.Click += (_, _) => Save(enable: false);

        var btnClose = new Button
        {
            Text = "关闭",
            Location = new Point(424, 242),
            Size = new Size(100, 32)
        };
        btnClose.Click += (_, _) => Close();

        Controls.Add(info);
        Controls.Add(lblProject);
        Controls.Add(_txtProject);
        Controls.Add(lblUrl);
        Controls.Add(_txtUrl);
        Controls.Add(lblPoll);
        Controls.Add(_poll);
        Controls.Add(_chkEnabled);
        Controls.Add(btnSave);
        Controls.Add(btnTest);
        Controls.Add(btnOff);
        Controls.Add(btnClose);
    }

    public static void ShowAlertDialog(IWin32Window? owner)
    {
        using var form = new ApsSqlAgentJobAlertForm();
        if (owner == null)
            form.ShowDialog();
        else
            form.ShowDialog(owner);
    }

    private static string GuessProject(ApsSqlAgentJobAlertConfig cfg)
    {
        try
        {
            var cs = ApsDatabaseRestoreService.ReadConnectionString();
            var (server, database) = ApsDatabaseRestoreService.ParseServerDatabase(cs);
            var organizeName = ApsSqlAgentJobAlertStore.TryReadCompanyOrganizeName(cs);
            return ApsSqlAgentJobAlertStore.ResolveProjectName(cfg, server, database, organizeName);
        }
        catch
        {
            return cfg.ProjectName ?? "";
        }
    }

    private ApsSqlAgentJobAlertConfig ReadUi(bool enable)
    {
        var existing = ApsSqlAgentJobAlertStore.Load();
        return new ApsSqlAgentJobAlertConfig
        {
            Enabled = enable,
            WebhookUrl = _txtUrl.Text.Trim(),
            ProjectName = _txtProject.Text.Trim(),
            PollSeconds = (int)_poll.Value,
            LongRunMinutes = existing.LongRunMinutes,
            LastInstanceId = existing.LastInstanceId,
            LastMorningReportDate = existing.LastMorningReportDate,
            LastAfternoonReportDate = existing.LastAfternoonReportDate
        };
    }

    private void Save(bool enable)
    {
        var cfg = ReadUi(enable);
        if (enable && !ApsWeComRobot.IsValidWebhookUrl(cfg.WebhookUrl))
        {
            MessageBox.Show(this, "请输入企业微信机器人 webhook 地址。", Text,
                MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        if (enable && cfg.LastInstanceId <= 0)
            cfg.LastInstanceId = 0;

        ApsSqlAgentJobAlertStore.Save(cfg);
        _chkEnabled.Checked = enable;
        MessageBox.Show(
            this,
            enable
                ? "已保存并启用。之后新出现的作业失败会推到企业微信（含项目名）。"
                : "已停用作业失败推送。",
            Text,
            MessageBoxButtons.OK,
            MessageBoxIcon.Information);
    }

    private async Task TestAsync()
    {
        var url = _txtUrl.Text.Trim();
        if (!ApsWeComRobot.IsValidWebhookUrl(url))
        {
            MessageBox.Show(this, "请输入企业微信机器人 webhook 地址。", Text,
                MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        try
        {
            var cfg = ReadUi(enable: _chkEnabled.Checked);
            var project = _txtProject.Text.Trim();
            if (string.IsNullOrWhiteSpace(project))
                project = GuessProject(cfg);

            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            var (ok, message) = await ApsWeComRobot.SendMarkdownAsync(
                http,
                url,
                ApsWeComRobot.Warning("【APS 作业告警测试】") + "\n"
                + "项目：" + project + "\n"
                + "机器：" + Environment.MachineName + "\n"
                + "这是一条测试消息，收到即表示机器人地址可用。");
            MessageBox.Show(this, message, Text, MessageBoxButtons.OK,
                ok ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
}
