# DayVDO Changelog / 更新日志

[English](#english) · [简体中文](#简体中文)

## English

### v1.1.0 — Multi-day to-dos and a menu bar agenda

**Before upgrading**

Quit the older version of DayVDO before opening v1.1.0 for the first time. DayVDO checks and copies your data into `~/Library/Application Support/DayVDO/Data/`, keeping the original file and backups. After migration, edits made in one version stay in that version. If you go back to v1.0.1, you’ll see the older copy of your data.

**Added**

- Schedule one to-do on several dates, even across months or with gaps between days. In the date picker, click individual days or drag across a range to select or deselect them.
- Track progress one day at a time in Today, Calendar, or the menu bar. A checkmark inside the progress ring marks a day as done. Checking off the last remaining day completes the to-do.
- Use **Complete entire to-do** to finish early, or **Reset progress** to clear the daily checkmarks.
- In Calendar, drag a single day to move it along with its progress. Hold Shift while dragging to move all dates together and preserve the gaps. Drag the end of a continuous run to extend or shorten it.
- Press Delete on a selected day of a multi-day to-do to remove just that date. To remove the whole to-do, right-click and choose **Delete entire to-do**.
- The macOS menu bar now shows a short title for the current time block. When blocks overlap, a count shows how many others are in progress.
- Click the DayVDO menu bar icon to see current and upcoming blocks with their times, view up to five other to-dos for today, or check off a to-do directly.

**Improved**

- In Calendar, each selected day shows the to-do’s title, progress ring, and tag color. Adjacent cards share a background, with gaps on unselected days.
- Date filters match only the selected days. The last selected date determines when a to-do becomes overdue.
- Copying a multi-day to-do in Calendar preserves the spacing between dates and starts the new copy with no progress.
- When dates change, DayVDO asks how to handle only the time blocks that fall outside the new selection. An overnight block is handled as a whole if it extends into an unselected day.
- Slow scrolling in Calendar settles on the nearest day in week view or the nearest week in month view. A short flick advances one week or month, while a longer flick can travel farther. You can reverse direction mid-animation.
- The month and year in the Calendar header start updating as soon as the calendar begins to snap into place.
- Switching between week and month views responds more quickly, including when you switch back mid-transition.
- Checking or unchecking a to-do in Today gives immediate feedback. The checkmark, strikethrough, and card move together as the item changes groups.
- When drawing a time block, its edges snap more readily to nearby blocks and stay aligned through small pointer movements.

**Fixed**

- Older versions can no longer overwrite the new app’s data. If multiple copies of v1.1.0 open the same data, only the first can edit it.
- DayVDO now leaves files in a newer, unsupported format intact and prompts you to update the app.
- If another app changes the data file before DayVDO saves, DayVDO keeps the file on disk, saves pending edits in `Data/Conflicts/`, and switches to read-only mode. Reopen DayVDO to review and restore a copy under **Settings → Data**.
- Fixed Calendar sometimes deleting a previously selected to-do or time block after you navigated away or switched views.
- After checking off every day of a multi-day to-do, you can now uncheck a specific day without undoing the last day you checked instead.
- Fixed month view hiding a multi-day to-do just because the previous day was full. Each day now fills its available rows before showing how many items remain hidden.
- Fixed Calendar occasionally opening on the wrong date, skipping months during rapid navigation, or moving in the wrong direction after reversing course.
- Fixed some visible to-dos becoming unclickable after filtering in Calendar.
- Fixed drag previews lingering when you switched calendar views during a drag.
- Fixed blurred or misplaced date labels after switching views and restored the translucent background of the Calendar toolbar and headers.
- Fixed jumps during rapid pinch-to-zoom gestures in Today and week view, and scrolling getting stuck after switching views mid-gesture.
- In Today, clearing an estimated duration and clicking outside the popover now removes the estimate.
- Pressing Return in the estimated duration popover saves and closes it without opening the scheduling dialog.

**Known issues**

- Saving an open to-do editor can overwrite progress recorded in the menu bar while the editor was open. Save your edits before checking off the same to-do in the menu bar.
- If you manually complete a multi-day to-do and then remove its unfinished dates, unchecking a remaining day can leave the progress count at 100% while the status reads **In Progress**.

### v1.0.1 — Backup recovery and to-do fixes

**Fixed**

- Fixed an issue where DayVDO could open an incomplete data file as an empty, editable list. DayVDO now opens in read-only mode and skips incomplete backups when looking for the latest usable copy.
- Fixed the time block count in the restore dialog. Before you confirm, DayVDO now lists how many blocks it can restore, how many it will skip because their to-dos are missing, and how many links to missing projects or tags it will remove.
- Fixed **All To-Dos** appearing empty after a restore when a selected project or tag was missing from the backup. Other filters stay in place.
- Fixed tutorial practice resetting which projects were expanded in **All To-Dos**.
- Fixed an issue where clicking **Save** left the to-do editor open if you only added spaces at the beginning or end of the title.

### v1.0.0 — In-app updates, backups, and calendar refinements

**Added**

- Added **DayVDO → Check for Updates…** in the menu bar. DayVDO checks for updates automatically by default. Enable automatic downloads and installation in **Settings → About**.
- Added **Export Backup…** and **Restore from Backup…** under **Settings → Data**. A backup includes to-dos, projects, tags, time blocks, and settings. You can use it to move your data to another Mac and review an item count before confirming a restore.

**Improved**

- Reduced whole-week snapping in Calendar’s week view, so short horizontal scrolls are more likely to stop on the day you intended.
- The popover opened by double-clicking a time block in Today or Calendar’s week view now follows the block as you scroll.

**Fixed**

- Fixed an issue where the sidebar highlighted the selected page while the main view sometimes stayed on the previous page.

### v0.9.3 — Backups, performance, and interface refinements

**Improved**

- Redesigned the DayVDO app icon.
- New automatic backups live in `Backups/Automatic`. DayVDO keeps the latest five there and leaves files in the parent `Backups` folder untouched.
- Large projects load their visible tasks first. Expanding, searching and scrolling a long project requires less work, and changing a task's status updates only the affected indexes.
- Switching from a busy calendar week to All To-Dos releases the outgoing time blocks sooner. At startup, DayVDO prepares project task order when first needed and still opens with your saved plans in place.
- Added dark versions of the tutorial recordings that follow the app's appearance. Videos loop automatically, start from the beginning when switching topics, and stop when the tutorial closes.
- Refined the getting-started welcome page, language and appearance controls, and practice prompts.
- On an empty timeline for today, **Nothing scheduled** now appears below the current-time line.
- Replaced pencil icons with text labels on edit controls in to-do and project menus and in project and tag management.
- Redesigned the time-block editor and unified its popover layout in Today and Calendar. Double-click a linked block's title to edit its to-do, or elsewhere on the block to edit its schedule. The popover opens beside the clicked location.
- Single-clicking a time block in Calendar now selects it without opening a popover.
- Renamed the deletion confirmation setting to **Confirm before deleting to-dos**.

**Fixed**

- Fixed an empty to-do list appearing when the main data file was missing despite an available backup. DayVDO now opens the latest readable automatic backup in read-only mode when the main file is missing or damaged. Choose **Restore Latest Backup** to resume editing. Backups from earlier versions are also supported.
- Fixed the editor staying open when saving an existing project or tag without making changes.
- Fixed VoiceOver reaching hidden to-dos in Today after hiding completed items or collapsing a group.
- Fixed animation switches for completing to-dos, changing task status in Calendar, opening date details from **Show More**, and navigating or snapping the calendar.

### v0.9.2 — Tutorials and calendar fixes

**Added**

- Added a bilingual changelog covering this and earlier releases, linked from the README.
- Added five optional lessons covering dates and estimated duration, time blocks, rescheduling in Calendar, projects and tags, and search and filters. Each lesson can be practiced with separate sample data.
- Added a Tutorials browser under **Settings → Help**. Select a topic to watch a short in-app recording or start its practice. Click a video to pause, resume, or replay it.
- Added **Schedule Time…** to the Today to-do menu so you can enter a start time directly.

**Improved**

- Rebuilt the first-run guide around a single to-do. Create and schedule it in Today, find its time block in Calendar, then mark it complete in All To-Dos.
- The introduction now explains the timeline before asking you to schedule anything. The Calendar step starts in month view and shows how to switch to week view.
- Moved practice prompts alongside the controls they refer to. The final step can guide you through Settings and Help to reopen the tutorials.
- Updated the welcome screen with the DayVDO icon and always-visible language and appearance controls. Language changes now update the open guide immediately.
- Redesigned the time-block popover to make the time and status easier to read and to give **Edit time block** a dedicated button.

**Fixed**

- Fixed some Settings controls retaining the previous language after an in-app language switch.
- Fixed a single click on the empty week-view timeline opening the scheduling popover and showing a blue focus outline.
- Fixed quitting DayVDO while an in-app popover is open.
- Fixed the completion circle in Calendar so clicking it marks a to-do complete or undoes completion.
- Fixed guide highlights that failed to enclose toolbar buttons and prompts that could briefly appear in the wrong place as a step changed.
- Fixed a flash when opening the new to-do editor for the first time during practice and placed keyboard focus in the title field.

### v0.9.1 — Duration settings and interface improvements

**Added**

- Added hours, minutes, and mixed display modes under **Settings → To-Dos & Scheduling → Estimated Duration Unit**. In mixed mode, entering 90 minutes in the minutes field now converts to 1 hour and 30 minutes.
- Added a separately configurable Calendar dragging animation for moving and resizing items, creating items by dragging, and returning items to their original position on Esc.
- Added a separately configurable Calendar animation for transitions between Not Started, In Progress, and Completed.
- Added a separately configurable All To-Dos list animation for items appearing or disappearing when to-dos, subtasks, or projects are added, deleted, or filtered.

**Improved**

- Refined the getting-started guide with shorter introductions and prompts that point to the app controls used during practice.
- Updated Settings with previews for animation effects and illustrations in the Glossary.
- Improved the filter popover so its scrollable options stay clear of the header.
- Added color dots to the project and tag pickers in the to-do editor. Tagged projects show their assigned tag color.
- Restored the list icon on the button that opens Calendar date details.
- Updated the DayVDO app icon.
- Rewrote the bilingual README and added screenshots of Today and Calendar.

**Fixed**

- Fixed the guide’s **System Default** language option so it follows the macOS language.
- Fixed a single click on an empty Today timeline opening the time-block editor.
- Fixed areas of the interface, including parts of the filter panel, that kept the old accent color.
- Fixed projects becoming impossible to collapse after being selected in a filter.
- Fixed an empty project disappearing when it was selected in a filter.

### v0.9.0 — Settings and getting started

**Added**

- Added an interactive guide for creating, scheduling, and completing a to-do. Practice uses separate sample data and can be resumed from **Settings → Help**.
- Added settings for the startup page, default urgency, and default time-block duration.
- Added customizable keyboard shortcuts and individual switches for animation effects.
- Added a glossary explaining terms used in DayVDO.

**Improved**

- Reorganized Settings into categories within the main window.
- Standardized the names of features and controls across the app.
- Removed the repeated heading and introductory text from the new to-do form.

### v0.8.2 — Subtask dragging and filter controls

**Improved**

- Made subtasks move out of the way more reliably during reordering, with fewer repeated shifts between adjacent rows and smoother feedback in larger projects.
- Moved project and tag filter choices into searchable multi-select panels. The search field stays in place while the results scroll.
- Removed the dash icon from the **None** urgency option in the to-do editor.
- Refined the appearance of the week/month calendar switcher.

### v0.8.1 — Timeline and drag refinements

**Improved**

- Clicking outside a selected time block now deselects it.
- Refined drag feedback when reordering subtasks in All To-Dos.
- Reduced unnecessary layout updates while interacting with time blocks in Today and Calendar.

**Fixed**

- Corrected time blocks that appeared lower on the Today and week timelines than their scheduled times.

### v0.8.0 — Planning and calendar improvements

**Added**

- Added date filters to All To-Dos and Calendar.
- Added the option to create a project directly from the to-do editor.

**Improved**

- Moved Calendar to the second position in the sidebar, followed by All To-Dos.
- Reorganized the to-do editor and added a clock icon beside Estimated Duration.
- Removed the dash icon from the **None** importance option in the to-do editor.
- Improved the responsiveness of Calendar’s week view when opening it or scrolling.
- Prepared the Today timeline before displaying the main window so existing time blocks appear with the first view.

**Fixed**

- Fixed scrolling in the Today to-do list spilling into the timeline upon reaching either end of the list.
- Fixed startup flicker caused by the selected appearance being applied after the window became visible.
- Fixed dragging a to-do to another week in Calendar’s week view.
- Fixed creating a standalone time block that ends at midnight. You can now drag down to 24:00 or drag up from it.
- Fixed dropping a subtask at the bottom of its project.

### v0.7.1 — Time-block editing and calendar navigation

**Improved**

- Refined the time-block editor layout. Press Return to save changes and close the editor.
- Improved the layout of time blocks that appear side by side on the timeline.
- Refined the appearance of the Scheduled and Unscheduled groups in Today.
- Aligned Today’s date controls with Calendar by moving **Today** and the previous and next buttons to the right.
- At startup, Today opens the timeline at the earliest scheduled block, or at the current time if nothing is scheduled.
- Drag a time block back to the to-do list to remove that block and keep the to-do.
- Enabled horizontal navigation between weeks within the week view.
- Removed the right-click toolbar options for displaying buttons as text only or as icons with text.

**Fixed**

- Reduced delays when switching Calendar between week and month views.
- Fixed visible flicker when Calendar refreshes.
- Fixed the appearance when switching from Dark back to the system setting.
- Fixed the week view divider so it follows the pointer during a drag.

### v0.7.0 — Timeline controls and rescheduling

**Improved**

- Single-click a time block to select it.
- Double-click the title of a linked time block to edit its to-do, or double-click elsewhere on the block to edit its schedule. The right-click menu also offers access to the linked to-do.
- Press Esc to close the time-block editor, including after drawing a standalone block.
- When rescheduling a to-do leaves linked blocks outside its new date range, choose whether to keep those blocks as standalone arrangements, delete them, or cancel the date change. Today’s list reflects the new date range after the change is saved.
- Improved snapping when drawing a standalone block near an existing block.
- For a to-do whose estimated time is fully scheduled, the drag prompt now says **Continue scheduling** without specifying a fixed 30-minute addition.
- Updated the Calendar week/month switcher to use a native segmented control.

**Fixed**

- Adjusted the current-time line to keep the time labels legible and preserve the color of blocks beneath it.

### v0.6.2 — Calendar filters and scrolling

**Added**

- Added Calendar filters that apply to the calendar grid, date details, and linked time blocks.

**Improved**

- Centered the week/month switcher in the toolbar, with a Liquid Glass appearance on supported macOS versions.
- Refined the translucent toolbar so content remains visible through it as it scrolls underneath.
- Improved Calendar scrolling performance.

### v0.6.1 — Sidebar and project-list refinements

**Improved**

- Reduced delays when switching between pages in the sidebar.

**Fixed**

- Fixed project folder icons shifting in All To-Dos.

### v0.6.0 — Week view and calendar editing

**Added**

- Added a week view with multi-day to-dos above the daily timelines. Drag the divider to give either section more room.
- Added drag-to-create in Calendar. Drag across empty dates to set the range for a new to-do.
- Added direct date editing in Calendar. Drag a to-do bar to move it or drag either end to adjust the date range.
- Added a right-click menu for calendar to-dos and Delete-key support for the selected bar. Selected items can also be edited with Return or copied and pasted onto another date.

**Improved**

- Added compatibility updates for macOS 27.

### v0.5.2 — All To-Dos filters and overdue items

**Added**

- Added filters to All To-Dos, including project, tag, and status.
- Made overdue to-dos visible in All To-Dos and added a dedicated Overdue filter.

**Improved**

- Reduced delays when switching between pages.

### v0.5.1 — In-progress status and planning fixes

**Added**

- Added an **In Progress** status for to-dos.
- Added separate start and end dates so a to-do can span multiple days.

**Improved**

- Highlighted the currently active time block on the Today timeline.
- Improved how tag colors appear in the to-do editor.
- Made the clickable area for calendar date selection align with its visible target.
- Enlarged the clickable area for opening or closing a project.

**Fixed**

- Fixed Calendar disappearing when the window was maximized.
- Fixed erratic upward scrolling in All To-Dos.
- Fixed the Scheduled and Unscheduled groups in Today failing to update immediately after scheduling changes.
- Fixed time blocks that could not be edited from the timeline.

### v0.5.0 — Daily timeline

**Added**

- Added a daily timeline to Today. Drag a to-do onto it to schedule time, or draw a standalone block in an empty slot.
- Added estimated duration to the to-do editor.

**Improved**

- Grouped Today’s list into Unscheduled, Scheduled, and Completed.

### v0.4.1 — Layout and scrolling fixes

**Improved**

- Adjusted control widths to accommodate longer translations.
- New projects start collapsed in All To-Dos. The app remembers each project’s expanded or collapsed state.

**Fixed**

- Fixed calendar scroll positioning when the window is resized.

### v0.4.0 — Data recovery and calendar navigation

**Added**

- Added automatic local backups and the option to recover from one if the main data file is damaged.

**Improved**

- Improved the feedback when a change could not be saved and made it possible to retry.
- Expanded undo and redo support for edits to to-dos, projects, and tags.
- Improved the way Calendar snaps to weeks and months during scrolling.

**Fixed**

- Kept saved to-do dates stable when switching time zones.

### v0.3.0 — Projects and tags

**Added**

- Added projects for grouping related to-dos, with expandable child lists and progress indicators in All To-Dos.
- Added color-coded tags for organizing to-dos across projects.

### v0.2.0 — Language and appearance settings

**Added**

- Added interface language selection.
- Added System, Light, and Dark appearance options.
- Added an urgency field alongside importance.

**Improved**

- Updated Calendar and the date picker.

### v0.1.0 — Initial version

**Added**

- Introduced DayVDO for macOS with Today, All To-Dos, and a monthly calendar.
- Added locally stored to-dos with notes, due dates, priorities, and completion status.

## 简体中文

### v1.1.0 — 多日待办与菜单栏日程

**升级前须知**

首次打开 v1.1.0 前，请先完全退出旧版 DayVDO。新版会校验原有数据并复制到 `~/Library/Application Support/DayVDO/Data/`，保留旧版的原文件和备份。迁移后，新旧版本各自保存修改。回到 v1.0.1 时，看到的是旧版保留的那份数据。

**新增**

- 一条待办可以安排在多个不连续的日期，也可以跨月选择。在日期选择器中单击可选中或取消某一天，拖动可批量选择或取消一段日期。
- 可在「今日安排」、日历或菜单栏逐日打勾。进度环中的对勾表示当天已做，所有选定日期都打勾后，整条待办自动完成。
- 在状态菜单中选择「完成整个待办」可提前结束任务，选择「重置进度」可清除每天的勾选记录。
- 在日历中拖动某一天，该天的完成记录会随日期一起移动。按住 Shift 拖动可整体改期，保留日期间隔。拖动连续日期的两端可延长或缩短这一段。
- 在日历中选中多日待办的某一天，按 Delete 只移除该日期。要删除整条待办，可右键选择「删除整个待办」。
- macOS 菜单栏会显示当前安排的简短标题。多项安排同时进行时，标题旁会显示其余安排的数量。
- 点击菜单栏中的 DayVDO 图标，可查看「当前安排」和「下一项安排」的起止时间，以及最多 5 条其他今日待办，也可直接勾选完成。

**改进**

- 多日待办在日历的每个选定日期都显示标题、进度环和标签色条。相邻卡片用底色相连，未选日期留空。
- 日期筛选只匹配选中的日期，是否逾期以最后一个选定日期为准。
- 在日历中复制多日待办时，副本保留原有日期间隔，完成进度从零开始。
- 改期时，只需确认如何处理落在新选日期之外的时间块。跨午夜的安排只要有一部分落在未选日期，就会整段处理。
- 日历慢速滚动时，周视图就近对齐到天，月视图就近对齐到周。快速短滑可翻一周或一个月，长滑可连续翻页，动画中途也能反向滑动。
- 滚动日历后松手，顶部年月标题会在日历开始吸附时同步更新。
- 加快周／月视图的切换响应，改善动画中途点回原视图时的过渡效果。
- 在「今日安排」勾选或取消完成时，卡片立即响应。对勾、删除线和卡片随分组变化一起过渡。
- 在时间线上拖动创建安排时，更容易对齐相邻时间块的边缘。吸附后轻微移动鼠标也能保持对齐。

**修复**

- 修复旧版可能覆盖新版数据的问题。同时运行多个 v1.1.0 时，只有最先打开这份数据的应用可以编辑。
- 打开更高版本保存且当前无法识别的数据文件时，DayVDO 会保留原文件并提示更新应用。
- 保存前若发现其他程序已改写数据文件，DayVDO 会保留磁盘上的文件，将本次编辑另存到 `Data/Conflicts/`，并切换到只读模式。重新打开应用后，可在「设置 → 数据」中核对并恢复副本。
- 修复日历翻页或切换视图后，按 Delete 可能误删先前选中的待办或时间块的问题。
- 修复多日待办逐日打勾、自动完成后，取消某一天的勾选却误取消最后一次勾选的问题。
- 修复多日待办因前一天排满而在次日仍被隐藏的问题。月视图现在会先用满每天可用的行数，再按实际隐藏数量显示「另有 X 项」。
- 修复日历偶尔打开到错误日期、快速连续翻月时漏翻，以及反向点击时翻错方向的问题。
- 修复在日历中切换筛选条件后，部分可见待办无法点击的问题。
- 修复拖动待办期间切换日历视图后，拖动预览残留的问题。
- 修复切换视图后日期文字模糊、错位的问题，恢复日历顶部工具栏、年月栏和星期栏的半透明效果。
- 修复「今日安排」和日历周视图快速捏合缩放时画面跳动，以及缩放中途切换视图后无法正常滚动的问题。
- 在「今日安排」清空预计时长并点击弹窗外部后，时长会恢复为未设置，卡片显示「—」。
- 在预计时长弹窗中按回车可保存并关闭弹窗，避免误开安排时间的窗口。

**已知问题**

- 编辑待办期间，如果在菜单栏勾选同一条待办，随后保存编辑可能覆盖刚记录的进度。请先保存编辑，再到菜单栏勾选。
- 手动完成整条多日待办后，如果移除尚未打勾的日期，再取消剩余某一天的勾选，状态可能变成「进行中」，进度却仍显示全部完成。

### v1.0.1 — 备份恢复与待办修复

**修复**

- 修复主数据文件不完整时，DayVDO 可能显示空列表并允许继续编辑的问题。现在会进入只读模式，查找最近可用的备份时也会跳过不完整的备份。
- 修复备份恢复窗口显示的时间块数量与实际恢复数量不一致的问题。确认前还会提示将跳过多少个找不到关联待办的时间块，以及将移除多少处失效的项目或标签关联。
- 修复从备份恢复后「总待办」可能显示为空的问题。如果备份中没有之前选中的项目或标签，会自动取消对应的筛选，保留其他筛选条件。
- 修复进入教程练习后，「总待办」中原本展开的项目可能被收起的问题。
- 修复编辑待办时，只在标题开头或结尾加了空格，点击「保存」后弹窗不关闭的问题。

### v1.0.0 — 应用内更新、备份与日历改进

**新增**

- 在菜单栏的「DayVDO」菜单中新增「检查更新…」。默认自动检查新版本，可在「设置 → 关于」开启自动下载并安装更新。
- 在「设置 → 数据」新增「导出备份…」和「从备份恢复…」。备份包含待办、项目、标签、安排和设置，可用于迁移到另一台 Mac。确认恢复前可以查看各类数据的数量。

**改进**

- 减弱日历周视图横向滚动时的整周吸附，小幅滑动时更容易停在想看的日期。
- 在「今日安排」或日历周视图双击安排后，弹窗会跟着安排一起滚动。

**修复**

- 修复侧栏已选中目标页面、右侧偶尔还停留在旧页面的问题。

### v0.9.3 — 备份恢复、性能与界面改进

**改进**

- 重新设计 DayVDO 应用图标。
- 新的自动备份存入 `Backups/Automatic`，保留最近五份。原 `Backups` 目录里的旧备份和手动存放的文件都会保留。
- 大项目优先加载屏幕内的子任务，展开、搜索和滚动长列表时更流畅。切换单条待办的完成状态时，只更新受影响的索引。
- 从时间块密集的日历周切到「总待办」时，更快释放离开页面的时间块。启动时按需准备项目内的任务顺序，第一屏仍直接显示已保存的安排。
- 教程演示视频新增深色版本，随应用外观切换。打开后自动循环播放，切换专题时从头播放对应视频，关闭教程后停止播放。
- 调整新手引导欢迎页、语言与外观控件及练习提示框的排版。
- 当天没有安排时，「这一天暂无安排」提示显示在当前时间指示线下方。
- 将待办和项目菜单、项目与标签管理中的铅笔编辑图标改为文字标签。
- 重新排版安排编辑器，统一「今日安排」和「日历」中的弹窗样式。双击关联时间块的标题可编辑原待办，双击块内其他位置可编辑安排，弹窗在点击位置旁展开。
- 日历中单击时间块即可选中，双击进入编辑。
- 将设置中的删除确认选项改名为「删除待办前询问」。

**修复**

- 修复主数据文件丢失后，有备份却显示空待办列表的问题。主数据丢失或损坏时，会以只读方式打开最近一份可用的自动备份，点击「恢复最近备份」即可继续编辑，也支持恢复旧版本的自动备份。
- 修复编辑已有项目或标签时，未作修改直接点「保存」却无法关闭弹窗的问题。
- 修复「今日安排」中隐藏已完成项或收起分组后，VoiceOver 仍能选中隐藏待办的问题。
- 修复部分动画开关未生效的问题。切换待办状态、从「更多」打开日期详情、切换周视图和月视图滚动吸附时，都会遵循对应的动画设置。

### v0.9.2 — 新手教程与日历修复

**新增**

- 新增中英双语更新日志，收录当前及以往版本的更新内容，可从 README 打开。
- 新增五个进阶练习，分别介绍日期与预计时长、时间块、日历改期、项目与标签、搜索与筛选。每个练习使用独立的示例数据。
- 「设置 → 帮助」新增「使用教程」窗口。选择专题即可观看应用内实录或开始练习，点击视频画面可暂停、继续或重播。
- 「今日安排」的待办菜单新增「安排时间…」，可直接输入开始时间。

**改进**

- 重做首次引导，用同一条待办串起三个页面。在「今日安排」新建并安排时间，到「日历」找到时间块，再到「总待办」标记完成。
- 引导先解释时间线的用途，再请用户安排时间。日历环节先展示月视图，再说明如何切到周视图。
- 将操作提示放到对应的控件旁。结尾可以逐步引导用户通过「设置」和「帮助」重新打开教程。
- 欢迎页使用 DayVDO 图标，直接展示语言和外观选项。切换语言后，当前引导界面即时更新。
- 重新排版时间块弹窗，让时间和状态更容易查看，并为「编辑安排」提供独立按钮。

**修复**

- 修复切换应用语言后，设置中的部分控件未即时更新的问题。
- 修复单击日历周视图的时间线空白处时，意外弹出安排窗口并出现蓝色焦点边框的问题。
- 修复应用内弹窗打开时无法退出 DayVDO 的问题。
- 修复日历中的待办完成圆圈无法点击的问题。现在可点击圆圈标记完成或取消完成。
- 修复引导高亮框无法完整包住工具栏按钮，以及切换步骤时提示框偶尔出现在错误位置的问题。
- 修复练习中首次打开新建待办窗口时的闪烁，并让光标直接落在标题输入框。

### v0.9.1 — 时长设置与界面改进

**新增**

- 「设置 → 待办与安排 → 预计时长单位」新增小时、分钟和混合三种模式。混合模式下，在分钟栏输入 90 会自动换算为 1 小时 30 分钟。
- 日历新增拖拽动画，涵盖移动、调整长短、拖动空白处创建以及按 Esc 回位，可在设置中单独关闭。
- 日历新增待办状态切换动画，涵盖未开始、进行中和已完成，可在设置中单独关闭。
- 「总待办」新增列表过渡动画。增删待办、子任务和项目，或筛选使条目隐藏、重新出现时，会播放过渡效果。此项可单独关闭。

**改进**

- 简化新手指引的介绍，让练习提示指向应用中的实际控件。
- 为动画设置加入效果预览，为词典添加示意图。
- 调整筛选弹窗的滚动区域，避免筛选选项与顶部标题重叠。
- 待办编辑器的项目与标签列表新增颜色圆点。带标签的项目显示所关联的标签颜色。
- 将日历日期详情按钮恢复为清单图标。
- 更新 DayVDO 应用图标。
- 重写中英双语 README，加入「今日安排」和「日历」截图。

**修复**

- 修复引导中「系统默认」语言选项未正确跟随 macOS 系统语言的问题。
- 修复单击「今日安排」的时间线空白处时意外打开安排弹窗的问题。
- 修复筛选面板等部分界面未随主题色更新的问题。
- 修复筛选选中某个项目后，该项目无法收起的问题。
- 修复筛选选中空项目后，该项目消失的问题。

### v0.9.0 — 设置与新手指引

**新增**

- 新增互动新手指引，可练习新建待办、安排时间和标记完成。练习使用独立的示例数据，可从「设置 → 帮助」继续。
- 新增启动页面、默认紧急度和默认安排时长设置。
- 新增自定义快捷键和分项动画开关。
- 新增词典，解释 DayVDO 使用的功能术语。

**改进**

- 将设置移入主窗口，并按类别重新组织。
- 统一应用各页面的功能名称与控件文案。
- 移除新建待办表单顶部重复的标题和说明。

### v0.8.2 — 子任务拖动与筛选

**改进**

- 改善项目内子任务拖动时的让位动画，减少相邻条目来回跳动，让大项目中的排序更顺畅。
- 项目和标签筛选改用可搜索的多选面板。滚动结果时，搜索框保持在原位。
- 移除待办编辑器中紧急度「无」选项前的横杠图标。
- 调整日历顶部周／月切换控件的样式。

### v0.8.1 — 时间线与拖动改进

**改进**

- 选中时间块后，点击其他位置即可取消选中。
- 改善「总待办」中拖动子任务排序时的反馈和动画。
- 减少「今日安排」和日历时间线在操作时间块时不必要的界面刷新。

**修复**

- 修复「今日安排」和周时间线上的时间块显示位置低于实际安排时间的问题。

### v0.8.0 — 今日安排与日历改进

**新增**

- 「总待办」和「日历」新增日期筛选。
- 新建或编辑待办时，可以直接创建项目。

**改进**

- 将「日历」移至侧栏第二项，「总待办」移至第三项。
- 重新排版待办编辑器，并为「预计时长」添加时钟图标。
- 移除待办编辑器中重要度「无」选项前的横杠图标。
- 改善日历周视图打开和滚动时的响应速度。
- 启动时先准备今日时间线，现有时间块随主窗口一同显示。

**修复**

- 修复「今日安排」中的待办列表滚动到顶或底时带动时间线的问题。
- 修复主窗口出现后才应用外观设置造成的启动闪烁。
- 修复日历周视图中的待办无法拖到其他周的问题。
- 修复普通安排无法拖动创建到午夜的问题。现在可向下拖到 24:00，也可从 24:00 向上拖出一段安排。
- 修复子任务无法拖到项目末尾的问题。

### v0.7.1 — 安排编辑与日历导航

**改进**

- 调整安排编辑弹窗的布局。编辑后按回车即可保存并关闭。
- 调整时间线中并排时间块的样式。
- 改善「今日安排」中「已安排」和「未安排」分组的外观。
- 将「今天」和前后日期按钮移到右侧，与日历的日期导航布局一致。
- 启动时，今日时间线定位到最早的安排。当天没有安排时，定位到当前时间。
- 将时间块拖回待办列表，可移除该时间块并保留待办。
- 日历周视图内可横向滚动切换周次。
- 移除顶部工具栏右键菜单中「仅文字」和「图标加文字」的显示选项。

**修复**

- 减少日历周／月视图切换时的卡顿。
- 修复日历刷新时的闪烁。
- 修复深色外观切回跟随系统时的显示问题。
- 修复日历周视图分隔线拖动时无法实时跟随光标的问题。

### v0.7.0 — 时间线交互与待办改期

**改进**

- 单击时间块即可选中。
- 双击关联时间块的标题可编辑待办，双击块内其他位置可编辑安排。也可通过右键菜单编辑关联待办。
- 在拖动空白时段等操作后打开的安排编辑弹窗中，按 Esc 可关闭。
- 待办改期后，如果部分时间块落在新日期范围之外，可以将这些时间块保留为普通安排、删除安排，或取消改期。保存后，「今日安排」的待办列表按新的日期范围显示。
- 改善在已有时间块附近拖动创建普通安排时的吸附。
- 待办排满预计时长后再次拖入时间线，提示选项显示「继续安排」。
- 日历周／月切换改用系统原生分段控件。

**修复**

- 调整当前时间线的绘制，避免红线遮挡左侧时间刻度或影响下方时间块的颜色。

### v0.6.2 — 日历筛选与滚动

**新增**

- 日历新增筛选，可同时作用于日历网格、日期详情和关联时间块。

**改进**

- 将周／月切换控件移到工具栏中央，并在支持的 macOS 版本上使用液态玻璃样式。
- 调整顶部工具栏的半透明效果，滚动到下方的内容仍可透过工具栏看到。
- 改善日历滚动性能。

### v0.6.1 — 页面切换与项目列表

**改进**

- 减少通过侧栏切换页面时的卡顿。

**修复**

- 修复「总待办」中项目文件夹图标跳动的问题。

### v0.6.0 — 日历周视图与直接编辑

**新增**

- 新增日历周视图，在每日时间线上方显示跨天待办。可拖动分隔线调整上下两区的空间。
- 可拖过日历中的空白日期，为新待办设置日期范围。
- 可直接拖动日历中的待办条改期，或拖动两端调整开始和结束日期。
- 日历待办新增右键菜单，选中后可按 Delete 删除、按回车编辑，也可复制并粘贴到另一个日期。

**改进**

- 适配 macOS 27。

### v0.5.2 — 总待办筛选与逾期提示

**新增**

- 「总待办」新增筛选，可按项目、标签和状态等条件查找待办。
- 「总待办」显示逾期状态，并添加独立的逾期筛选条件。

**改进**

- 减少切换页面时的卡顿。

### v0.5.1 — 进行中状态与安排修复

**新增**

- 待办新增「进行中」状态。
- 待办可分别设置开始和结束日期，覆盖连续多天。

**改进**

- 在今日时间线上突出显示当前正在进行的安排。
- 改善待办编辑器中的标签颜色显示。
- 将日历日期的可点击区域与视觉位置对齐。
- 扩大项目展开和收起按钮的可点击区域。

**修复**

- 修复窗口最大化后日历消失的问题。
- 修复「总待办」向上滚动时出现的异常跳动。
- 修复安排变化后，「今日安排」中的「已安排」和「未安排」分组未及时刷新的问题。
- 修复部分时间块无法从时间线编辑的问题。

### v0.5.0 — 每日时间线

**新增**

- 在「今日」页面新增每日时间线。可把待办拖入时间线留出时间，也可在空白时段拖出普通安排。
- 待办编辑器新增预计时长。

**改进**

- 「今日」待办列表按未安排、已安排和已完成分组。

### v0.4.1 — 布局与滚动修复

**改进**

- 调整控件宽度以适应较长的译文。
- 「总待办」中新项目默认收起，应用会记住各项目的展开状态。

**修复**

- 修复调整窗口大小时的日历滚动定位问题。

### v0.4.0 — 数据恢复与日历导航

**新增**

- 新增自动本地备份。主数据文件损坏时，可以选择从备份恢复。

**改进**

- 改善数据保存失败时的提示，并支持重试。
- 扩展待办、项目和标签编辑的撤销与重做支持。
- 改善日历滚动时按周和月定位的体验。

**修复**

- 修复切换时区时已保存的待办日期可能发生偏移的问题。

### v0.3.0 — 项目与标签

**新增**

- 新增项目，用于归拢相关待办。「总待办」可展开项目下的子任务并查看项目进度。
- 新增颜色标签，可跨项目分类待办。

### v0.2.0 — 语言与外观设置

**新增**

- 新增界面语言选择。
- 新增跟随系统、浅色和深色外观设置。
- 待办可分别设置重要度与紧急度。

**改进**

- 改进日历和日期选择控件。

### v0.1.0 — 初始版本

**新增**

- 推出 macOS 版 DayVDO，提供「今日」「总待办」和月历。
- 可为待办填写备注、截止日期和优先级，并记录完成状态。待办数据保存在本机。
