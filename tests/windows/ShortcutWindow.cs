// Receives only the two editor commands in this test window. Its title exposes the counts to AHK.
using System;
using System.Windows.Forms;

internal sealed class ShortcutWindow : Form
{
    private int chatCount;
    private int panelCount;

    private ShortcutWindow()
    {
        UpdateTitle();
        Shown += delegate { Activate(); };
    }

    private void UpdateTitle()
    {
        Text = String.Format("HyperCapsLock fixture | chat={0} panel={1}", chatCount, panelCount);
    }

    protected override bool ProcessCmdKey(ref Message message, Keys keys)
    {
        if (keys == (Keys.Control | Keys.L))
            chatCount++;
        else if (keys == (Keys.Control | Keys.J))
            panelCount++;
        else
            return base.ProcessCmdKey(ref message, keys);

        UpdateTitle();
        return true;
    }

    [STAThread]
    private static void Main()
    {
        Application.Run(new ShortcutWindow());
    }
}
