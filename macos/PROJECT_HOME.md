# Project home

Add the project home directory to your `config.ghostty` (open it with Ghostty's **Open Config** command):

```ghostty
macos-project-home-directory = /absolute/path/to/projects
macos-project-home-suffixes = -api,-admin,-admin-api
```

The directory setting is required to show the home icon. The suffixes are optional and default to `-api,-admin,-admin-api`. The home tab lists each immediate directory inside `macos-project-home-directory` as a group, then lists only matching child directories in that group. Search matches group and child directory names.

Select a child directory to open a new terminal tab with that directory as its working directory. Tabs opened from a project keep the group name as a fixed title prefix (for example, `PCUU | zsh`), including when the shell title changes or the tab is renamed. Ordinary tabs are unchanged. The list refreshes on Ghostty configuration reload and each time the home icon is clicked. If the configured directory does not exist, the icon is hidden.

Each card displays the group name once and lists its matching directory roles (Api, Admin-Api, Admin or a custom suffix). Cards reserve only the two standard repository rows; cards in each visual grid row share the tallest intrinsic height of that row, without padding unrelated rows. The grid adapts to window width and search results. Icon buttons open terminals or switch and pull the test/master branches when Git is available. Sourcetree and IntelliJ IDEA buttons are shown only when the corresponding application is installed. Hover over a button to see its action and directory. The title-bar plus button, native tab-bar plus button, New Tab menu command and Finder's New Ghostty Tab Here service can create terminal tabs even when Projects is the only remaining tab.

Cards highlight their border, surface and folder icon on hover without becoming clickable. Icon buttons have separate hover, keyboard focus and pressed feedback, and at least a 44-point action target. Motion follows the system Reduce Motion setting.
