(function () {
  var storageKey = "timemd-viz-studio-v1";
  var app;
  var store;
  var resizeTimer = 0;

  var state = {
    visualization: "overview",
    colorScheme: "theme",
    dataFilter: "Core",
    params: {}
  };

  var visualizations = [
    viz("overview", "Overview Dashboard", "Core", "Plugin overview block with total time, trend, heatmap, and top apps.", ["overview", "dashboard", "screen time"], { view: "overview", days: 14, limit: 6 }),
    viz("total-time-stat", "Total Time Stat", "Core", "Single KPI card for total tracked time across the loaded time.md export.", ["stat", "kpi", "total time"], { view: "stat", metric: "total_time", title: "Total screen time" }),
    viz("peak-day-stat", "Peak Day Stat", "Core", "Single KPI card that surfaces the highest-usage day in the export window.", ["stat", "peak", "daily"], { view: "stat", metric: "peak_day", title: "Peak day" }),
    viz("trend-chart", "Trend Chart", "Core", "Daily screen-time line chart rendered by the Obsidian plugin chart code.", ["trend", "line chart"], { view: "trend-chart", days: 14, title: "Daily focus trend" }),
    viz("calendar-heatmap", "Calendar Heatmap", "Core", "Weekday-by-hour heatmap for spotting recurring screen-time rhythms.", ["heatmap", "calendar", "hours"], { view: "heatmap", title: "Weekly activity heatmap" }),
    viz("contribution-heatmap", "Contribution Heatmap", "Core", "GitHub-style daily activity heatmap with focus and context-switch annotations.", ["calendar", "contribution", "daily"], { view: "contribution-heatmap", title: "Daily activity" }),
    viz("date-hour-heatmap", "Date × Hour Heatmap", "Core", "Range-aware heatmap with one row per date and 24 hourly columns.", ["calendar", "hourly", "range"], { view: "date-hour-heatmap", title: "Date × hour activity" }),
    viz("app-rhythm", "App Rhythm", "Core", "Top apps by hour of day for quickly seeing recurring work rhythms.", ["apps", "hours", "rhythm"], { view: "app-rhythm", limit: 8, title: "App rhythm" }),

    viz("top-apps", "Top Apps", "Apps", "Ranked app usage bars with duration totals and plugin-native formatting.", ["apps", "bars"], { view: "top-apps", limit: 8, title: "Top apps" }),
    viz("categories", "Categories", "Apps", "Category usage bars for work, developer tools, communication, and entertainment.", ["categories", "bars"], { view: "categories", limit: 8, title: "Categories" }),
    viz("category-balance", "Category Balance", "Apps", "Category balance across the export range with dated matrix support and a totals fallback.", ["categories", "balance", "range"], { view: "category-balance", limit: 8, title: "Category balance" }),
    viz("recent-sessions", "Recent Sessions", "Sessions", "Recent raw sessions list with app name, start time, and duration.", ["sessions", "details"], { view: "details", limit: 9, title: "Recent sessions" }),
    viz("transition-sankey", "Attention Flow Sankey", "Sessions", "Sankey-style app transition flow chart from time.md context transitions.", ["sessions", "transitions", "sankey"], { view: "transition-sankey", limit: 8, title: "Attention flow" }),
    viz("app-lanes", "Timeline with Lanes", "Sessions", "Single-day 24-hour timeline split into app lanes.", ["sessions", "timeline", "lanes"], { view: "app-lanes", limit: 8, title: "App lanes" }),
    viz("session-waterfall", "Session Waterfall", "Sessions", "Chronological session waterfall with duration-scaled bars for rapid switching days.", ["sessions", "timeline", "waterfall"], { view: "session-waterfall", limit: 40, title: "Session waterfall" }),
    viz("fragmentation-scatter", "Focus vs Fragmentation", "Sessions", "Each day plotted by active time and context switches per hour.", ["sessions", "scatter", "focus"], { view: "fragmentation-scatter", title: "Focus vs fragmentation" }),
    viz("day-archetypes", "Day Archetypes", "Sessions", "Heuristic labels for deep work, comms-heavy, browsing-heavy, fragmented, and low-activity days.", ["sessions", "classification", "daily"], { view: "day-archetypes", limit: 14, title: "Day archetypes" }),
    viz("projects", "Projects", "Projects", "Project-oriented usage summary powered by the plugin's projects renderer.", ["projects", "categories"], { view: "projects", limit: 8, title: "Projects" }),
    viz("distribution", "Distribution", "Projects", "Donut-style category distribution with stats, legend, and labels.", ["distribution", "donut"], { view: "distribution", stats: true, legend: true, label: true, title: "Time distribution" }),

    viz("web-history-timeline", "Web History Timeline", "Web", "Browser timeline preview using time.md web history export sections.", ["web", "timeline", "browser history"], { view: "web-history", tab: "timeline", limit: 12, title: "Web history" }),
    viz("web-history-domains", "Top Domains", "Web", "Domain rollup for visits and estimated duration from the web history renderer.", ["web", "domains"], { view: "web-history", tab: "domains", limit: 8, title: "Top domains" }),
    viz("web-history-activity", "Web Activity", "Web", "Activity view that groups browser visits into daily and hourly patterns.", ["web", "activity"], { view: "web-history", tab: "activity", title: "Web activity" }),

    viz("period-comparison", "Period Comparison", "Reports", "Current vs previous period dashboard with biggest app increases and decreases.", ["reports", "comparison", "deltas"], { view: "reports", groupBy: "app", format: "csv", title: "Period comparison" }),
    viz("report-app", "Report by App", "Reports", "Copy-ready report preview grouped by application.", ["reports", "csv", "apps"], { view: "reports", groupBy: "app", format: "csv", title: "App report" }),
    viz("report-category", "Report by Category", "Reports", "Copy-ready report preview grouped by time.md category.", ["reports", "categories", "markdown"], { view: "reports", groupBy: "category", format: "markdown", title: "Category report" }),
    viz("report-day", "Report by Day", "Reports", "Daily report preview for recurring reviews and weekly summaries.", ["reports", "days", "json"], { view: "reports", groupBy: "day", format: "json", title: "Daily report" }),

    viz("input-stats", "Input Stats", "Input", "Keyboard and pointer tracking overview from the input destination export.", ["input", "keyboard", "mouse"], { view: "input-stats", title: "Input stats" }),
    viz("cursor-heatmap", "Cursor Heatmap", "Input", "Screen-space cursor heatmap rendered from raw pointer bins.", ["input", "cursor", "heatmap"], { view: "cursor-heatmap", height: 380, title: "Cursor heatmap" }),
    viz("typing-intensity", "Typing Intensity", "Input", "Keystroke intensity chart for understanding writing and coding bursts.", ["input", "typing", "trend"], { view: "typing-intensity", height: 280, title: "Typing intensity" }),
    viz("top-keys", "Top Keys", "Input", "Most-used key labels from the input tracking export.", ["input", "keys"], { view: "top-keys", limit: 10, title: "Top keys" }),
    viz("top-words", "Top Words", "Input", "Top typed words rendered with privacy-friendly sample data.", ["input", "words"], { view: "top-words", limit: 10, title: "Top words" }),
    viz("input-activity", "Input Activity", "Input", "Combined input activity view for keyboard and mouse events.", ["input", "activity"], { view: "input-activity", title: "Input activity" })
  ];

  var categoryLabels = {
    all: "All data",
    Core: "Overview & trends",
    Apps: "Apps & categories",
    Sessions: "Sessions",
    Projects: "Projects",
    Web: "Web history",
    Reports: "Reports",
    Input: "Input tracking"
  };

  var dataFilterSlugs = {
    all: "all-time-data",
    Core: "overview-trends",
    Apps: "apps-categories",
    Sessions: "sessions-details",
    Projects: "projects-distribution",
    Web: "web-history",
    Reports: "reports-export",
    Input: "input-tracking"
  };

  var colorSchemeSlugs = {
    theme: "theme-colors",
    "time-md": "time-md-colors",
    monochrome: "monochrome-colors",
    "warm-console": "warm-console-colors",
    "graphite-violet": "graphite-violet-colors",
    system: "system-colors",
    "editor-dark": "editor-dark-colors",
    midnight: "midnight-colors",
    daybreak: "daybreak-colors"
  };

  var colorSchemeOptions = [
    palette("theme", "Obsidian", "Follow the current site/Obsidian theme.", ["var(--color-tertiary)", "#0ea5e9", "#64748b"]),
    palette("time-md", "time.md", "The original Geist-inspired blue system from the macOS app.", ["#006bff", "#28a948", "#ff9300"]),
    palette("monochrome", "Monochrome", "Strict black, white, and graphite neutrals.", ["#111111", "#737373", "#b8b8b8"]),
    palette("warm-console", "Warm Console", "Warm industrial panels with red-orange controls.", ["#e64218", "#f0a000", "#1f8d50"]),
    palette("graphite-violet", "Graphite Violet", "Charcoal notes-app surfaces with violet highlights.", ["#8f6df6", "#5eb6f7", "#74c48f"]),
    palette("system", "System", "Polished platform grays with blue emphasis.", ["#007aff", "#34c759", "#ff9500"]),
    palette("editor-dark", "Editor Dark", "Dark code-editor chrome with blue focus.", ["#007acc", "#4ec9b0", "#dcdcaa"]),
    palette("midnight", "Midnight", "Deep navy nighttime palette with cyan focus.", ["#82aaff", "#7fdbca", "#addb67"]),
    palette("daybreak", "Daybreak", "Soft daylight palette with blue-gray contrast.", ["#4876d6", "#08979c", "#b87500"])
  ];

  var commonOptions = [
    option("view", "overview, stat, trend-chart, heatmap, contribution-heatmap, date-hour-heatmap, app-rhythm, top-apps, categories, category-balance, details, transition-sankey, app-lanes, session-waterfall, fragmentation-scatter, day-archetypes, projects, distribution, web-history, reports, input-*", "required", "Selects the plugin renderer for the timemd code block."),
    option("title", "text", "none", "Adds a heading above non-stat embedded blocks."),
    option("limit", "number", "renderer default", "Limits rows for app, session, web history, report, and input lists."),
    option("days", "number", "all days", "Restricts trend and overview charts to the latest N days."),
    option("date", "YYYY-MM-DD, today, yesterday", "none", "Filters the overview block to a single day when raw sessions are present."),
    option("height", "pixels", "renderer default", "Controls taller input visualizations such as cursor heatmaps."),
    option("colorScheme / palette", "theme, time-md, monochrome, warm-console, graphite-violet, system, editor-dark, midnight, daybreak", "plugin setting", "Uses one of the real macOS app theme presets supported by the Obsidian plugin."),
    option("bare", "true or false", "false", "Removes the default timemd embed wrapper styling for tighter notes.")
  ];

  var visualizationDocs = {
    overview: doc("All-in-one dashboard for a time.md export: stats, trend, heatmap, and top apps.", "summary, apps, trend, heatmap, and sessions sections.", [option("sections", "stats, trend, heatmap, apps", "all", "Comma-separated overview sections to include.")]),
    "total-time-stat": doc("Large single-number KPI for total screen time.", "summary total_seconds, with category/app fallback.", [option("metric", "total_time, top_app, apps_count, days, peak_day", "total_time", "Chooses the stat value.")]),
    "peak-day-stat": doc("Large single-number KPI for the highest-usage day.", "trend section.", [option("metric", "peak_day", "peak_day", "Chooses peak day output.")]),
    "trend-chart": doc("Line chart of daily total screen time.", "trend section.", [option("days", "number", "all days", "Shows only the latest N days.")]),
    "calendar-heatmap": doc("Weekday by hour intensity grid.", "heatmap section.", []),
    "contribution-heatmap": doc("Daily contribution-style heatmap with optional context/focus annotations.", "trend, context_switches, and focus_blocks sections.", []),
    "date-hour-heatmap": doc("One row per date with 24 hourly cells from raw sessions.", "sessions section, plus optional annotations.", []),
    "app-rhythm": doc("Top app activity by hour of day.", "sessions section.", [option("limit", "number", "8", "Maximum app rows.")]),
    "top-apps": doc("Ranked app usage bars.", "apps section.", [option("limit", "number", "10", "Maximum app rows.")]),
    categories: doc("Ranked category usage bars.", "categories section.", [option("limit", "number", "10", "Maximum category rows.")]),
    "category-balance": doc("Category balance over a range, using dated matrix rows when present and category totals otherwise.", "daily_matrix/hourly_matrix or categories section.", [option("limit", "number", "10", "Maximum category rows.")]),
    "recent-sessions": doc("Recent session list for exact app usage periods.", "sessions section.", [option("limit", "number", "10", "Maximum session rows.")]),
    "transition-sankey": doc("Sankey-style attention flow between apps.", "app_transitions section.", [option("limit", "number", "8", "Maximum app nodes before aggregation.")]),
    "app-lanes": doc("Latest-day 24-hour timeline split into app lanes.", "sessions section.", [option("limit", "number", "8", "Maximum app lanes before Other.")]),
    "session-waterfall": doc("Chronological latest-day session waterfall with duration bars.", "sessions section.", [option("limit", "number", "60", "Maximum sessions rendered.")]),
    "fragmentation-scatter": doc("Daily active time vs context-switch intensity scatter plot.", "trend, sessions, and context_switches sections.", []),
    "day-archetypes": doc("Heuristic day classification table.", "trend, sessions, and context_switches sections.", [option("limit", "number", "14", "Maximum days rendered.")]),
    projects: doc("Project-style summary based on categorized time, with app-level breakdowns when mappings are available.", "categories plus apps/daily matrix category mappings.", [option("limit", "number", "renderer default", "Limits project/category rows.")]),
    distribution: doc("Category distribution with optional stats, legend, and labels.", "categories section.", [option("stats", "true or false", "true", "Shows summary numbers."), option("legend", "true or false", "true", "Shows category legend."), option("label", "true or false", "true", "Shows the distribution label above the chart.")]),
    "web-history-timeline": doc("Recent browser visits timeline.", "browsing_history section.", [option("tab", "timeline, domains, activity", "timeline", "Selects the web history tab."), option("browser", "browser name", "All", "Filters to one browser.")]),
    "web-history-domains": doc("Top domains by visit count and duration.", "top_domains and browsing_history sections.", [option("limit", "number", "all", "Limits domain rows.")]),
    "web-history-activity": doc("Browser activity patterns over time.", "browsing_history section.", []),
    "period-comparison": doc("Current vs previous period dashboard with before/after bars and biggest app deltas.", "period_comparison section.", [option("groupBy", "app, category, day", "app", "Report grouping shown below the comparison."), option("format", "csv, json, markdown", "csv", "Displayed copy format.")]),
    "report-app": doc("Export-ready report grouped by app.", "apps section.", [option("groupBy", "app, category, day", "app", "Report grouping."), option("format", "csv, json, markdown", "csv", "Displayed copy format.")]),
    "report-category": doc("Export-ready report grouped by category.", "categories section.", [option("groupBy", "app, category, day", "category", "Report grouping."), option("format", "csv, json, markdown", "markdown", "Displayed copy format.")]),
    "report-day": doc("Export-ready report grouped by day.", "trend section.", [option("groupBy", "app, category, day", "day", "Report grouping."), option("format", "csv, json, markdown", "json", "Displayed copy format.")]),
    "input-stats": doc("Input tracking overview cards.", "input typing, key, word, cursor, and mouse sections.", []),
    "cursor-heatmap": doc("Cursor position heatmap with optional clicks.", "input_cursor_heatmap and input_raw_mouse_events sections.", [option("height", "pixels", "420", "Rendered heatmap height.")]),
    "typing-intensity": doc("Timeline of keystroke bursts.", "input_typing_intensity section.", [option("height", "pixels", "240", "Rendered chart height.")]),
    "top-keys": doc("Most-used keys.", "input_top_keys section.", [option("limit", "number", "10", "Maximum key rows.")]),
    "top-words": doc("Most-used words.", "input_top_words section.", [option("limit", "number", "10", "Maximum word rows.")]),
    "input-activity": doc("Combined input event activity view.", "input_raw_keystrokes and input_raw_mouse_events sections.", [])
  };

  var parameterEditors = {
    metric: param("metric", "Metric", "select", "Choose which stat value to render.", { options: ["total_time", "top_app", "apps_count", "days", "peak_day"] }),
    title: param("title", "Title", "text", "Optional heading shown above the embed."),
    sections: param("sections", "Overview sections", "checklist", "Pick which overview panels to include.", { options: ["stats", "trend", "heatmap", "apps"], defaultValue: ["stats", "trend", "heatmap", "apps"] }),
    days: param("days", "Days", "number", "Restrict trend-based charts to the latest N days.", { min: 1, max: 365, step: 1, placeholder: "all" }),
    date: param("date", "Date", "text", "Filter overview data to today, yesterday, or YYYY-MM-DD.", { placeholder: "today, yesterday, or 2026-06-29" }),
    limit: param("limit", "Limit", "number", "Maximum rows, lanes, nodes, or sessions shown.", { min: 1, max: 100, step: 1 }),
    height: param("height", "Height", "number", "Chart canvas height in pixels.", { min: 160, max: 900, step: 20 }),
    tab: param("tab", "Web history tab", "select", "Choose the browser-history view.", { options: ["timeline", "domains", "activity"] }),
    browser: param("browser", "Browser filter", "text", "Optional browser name to isolate, such as Safari or Arc.", { placeholder: "All browsers" }),
    groupBy: param("groupBy", "Group by", "select", "Report grouping used in the rendered table and export copy.", { options: ["app", "category", "day"] }),
    format: param("format", "Export format", "select", "Format shown by the report export preview.", { options: ["csv", "json", "markdown"] }),
    stats: param("stats", "Show stats", "boolean", "Toggle the distribution stats card."),
    legend: param("legend", "Show legend", "boolean", "Toggle the distribution category legend."),
    label: param("label", "Show label", "boolean", "Toggle the distribution label above the donut."),
    bare: param("bare", "Bare embed", "boolean", "Remove wrapper background, border, and padding.", { defaultValue: false })
  };

  var parameterOrder = ["metric", "title", "sections", "days", "date", "limit", "height", "tab", "browser", "groupBy", "format", "stats", "legend", "label", "bare"];

  function viz(id, label, category, description, tags, config) {
    return { id: id, label: label, category: category, renderer: "html", description: description, tags: tags, config: config };
  }

  function option(name, values, defaultValue, description) {
    return { name: name, values: values, defaultValue: defaultValue, description: description };
  }

  function param(name, label, type, description, options) {
    return Object.assign({ name: name, label: label, type: type, description: description }, options || {});
  }

  function doc(summary, data, options) {
    return { summary: summary, data: data, options: options || [] };
  }

  function palette(id, label, description, colors) {
    return { id: id, label: label, description: description, colors: colors };
  }

  function sampleReport() {
    var days = [];
    var start = new Date("2026-06-15T00:00:00");
    for (var i = 0; i < 14; i += 1) {
      var d = new Date(start);
      d.setDate(start.getDate() + i);
      days.push(d.toISOString().slice(0, 10));
    }
    var appCatalog = [
      { app_name: "Xcode", category: "Developer Tools", bundle_id: "com.apple.dt.Xcode", total_seconds: 39840, session_count: 42 },
      { app_name: "Obsidian", category: "Productivity", bundle_id: "md.obsidian", total_seconds: 32400, session_count: 35 },
      { app_name: "Safari", category: "Web Browsing", bundle_id: "com.apple.Safari", total_seconds: 29160, session_count: 68 },
      { app_name: "Terminal", category: "Developer Tools", bundle_id: "com.apple.Terminal", total_seconds: 25200, session_count: 31 },
      { app_name: "Figma", category: "Design", bundle_id: "com.figma.Desktop", total_seconds: 17820, session_count: 18 },
      { app_name: "Slack", category: "Communication", bundle_id: "com.tinyspeck.slackmacgap", total_seconds: 14400, session_count: 55 },
      { app_name: "Mail", category: "Communication", bundle_id: "com.apple.mail", total_seconds: 9480, session_count: 37 },
      { app_name: "Notion", category: "Productivity", bundle_id: "notion.id", total_seconds: 8700, session_count: 14 },
      { app_name: "Messages", category: "Communication", bundle_id: "com.apple.MobileSMS", total_seconds: 7320, session_count: 44 },
      { app_name: "Linear", category: "Business", bundle_id: "com.linear", total_seconds: 6900, session_count: 21 },
      { app_name: "Arc", category: "Web Browsing", bundle_id: "company.thebrowser.Browser", total_seconds: 5400, session_count: 19 },
      { app_name: "Finder", category: "Utilities", bundle_id: "com.apple.finder", total_seconds: 4200, session_count: 33 },
      { app_name: "Music", category: "Entertainment", bundle_id: "com.apple.Music", total_seconds: 3600, session_count: 11 },
      { app_name: "Simulator", category: "Developer Tools", bundle_id: "com.apple.iphonesimulator", total_seconds: 9600, session_count: 18 }
    ];
    var appNames = appCatalog.map(function (app) { return app.app_name; });
    var appByName = appCatalog.reduce(function (map, app) { map[app.app_name] = app; return map; }, {});
    var categories = ["Developer Tools", "Productivity", "Web Browsing", "Communication", "Design", "Business", "Utilities", "Entertainment"];
    var apps = appCatalog.map(function (app) {
      return { app_name: app.app_name, category: app.category, bundle_id: app.bundle_id, total_seconds: app.total_seconds, session_count: app.session_count };
    }).sort(function (a, b) { return b.total_seconds - a.total_seconds; });
    var categoryTotals = appCatalog.reduce(function (map, app) {
      map[app.category] = (map[app.category] || 0) + app.total_seconds;
      return map;
    }, {});
    var cats = categories.map(function (name) {
      return { category: name, total_seconds: categoryTotals[name] || 0 };
    }).filter(function (cat) { return cat.total_seconds > 0; });
    var trend = days.map(function (day, i) {
      return { date: day, total_seconds: Math.round((4.2 + Math.sin(i / 1.7) * 1.1 + (i % 4) * 0.32) * 3600) };
    });
    var heatmap = [];
    for (var weekday = 1; weekday <= 7; weekday += 1) {
      for (var hour = 7; hour <= 23; hour += 1) {
        var focus = hour >= 9 && hour <= 17 ? 1 : 0.35;
        var evening = hour >= 20 ? 0.52 : 0;
        var weekend = weekday >= 6 ? 0.55 : 1;
        var total = Math.round((focus + evening) * weekend * (900 + ((weekday * hour) % 7) * 190));
        if (total > 240) heatmap.push({ weekday: weekday, hour: hour, total_seconds: total });
      }
    }
    var sessions = [];
    function addSession(day, appName, start, durationSeconds) {
      var parts = start.split(":").map(Number);
      var startMinutes = parts[0] * 60 + parts[1];
      var endMinutes = Math.min(23 * 60 + 59, startMinutes + Math.max(1, Math.round(durationSeconds / 60)));
      var endHour = Math.floor(endMinutes / 60);
      var endMinute = endMinutes % 60;
      var appMeta = appByName[appName] || { category: "Uncategorized", bundle_id: "" };
      sessions.push({
        app_name: appName,
        category: appMeta.category,
        bundle_id: appMeta.bundle_id,
        start_time: day + "T" + String(parts[0]).padStart(2, "0") + ":" + String(parts[1]).padStart(2, "0") + ":00",
        end_time: day + "T" + String(endHour).padStart(2, "0") + ":" + String(endMinute).padStart(2, "0") + ":00",
        duration_seconds: durationSeconds
      });
    }

    var latestDay = days[days.length - 1];
    [
      ["Finder", "07:34", 4 * 60], ["Mail", "07:42", 9 * 60], ["Slack", "07:55", 7 * 60], ["Linear", "08:08", 18 * 60],
      ["Obsidian", "08:32", 24 * 60], ["Safari", "09:01", 11 * 60], ["Xcode", "09:15", 42 * 60],
      ["Terminal", "10:02", 13 * 60], ["Xcode", "10:18", 36 * 60], ["Simulator", "10:57", 9 * 60], ["Slack", "10:59", 5 * 60],
      ["Safari", "11:07", 16 * 60], ["Obsidian", "11:28", 31 * 60], ["Messages", "12:04", 3 * 60],
      ["Arc", "12:12", 18 * 60], ["Figma", "13:02", 43 * 60], ["Slack", "13:51", 8 * 60],
      ["Linear", "14:03", 22 * 60], ["Xcode", "14:30", 48 * 60], ["Terminal", "15:23", 17 * 60],
      ["Obsidian", "15:45", 29 * 60], ["Safari", "16:19", 14 * 60], ["Xcode", "16:38", 34 * 60],
      ["Mail", "17:18", 6 * 60], ["Slack", "17:28", 10 * 60], ["Linear", "17:44", 19 * 60],
      ["Figma", "18:11", 32 * 60], ["Notion", "18:49", 14 * 60], ["Arc", "19:06", 24 * 60], ["Obsidian", "19:36", 35 * 60],
      ["Safari", "20:18", 27 * 60], ["Xcode", "20:53", 28 * 60], ["Terminal", "21:27", 15 * 60],
      ["Messages", "21:48", 2 * 60], ["Obsidian", "22:02", 26 * 60], ["Safari", "22:35", 19 * 60], ["Music", "23:03", 24 * 60]
    ].forEach(function (row) { addSession(latestDay, row[0], row[1], row[2]); });

    days.slice(0, -1).forEach(function (day, dayIndex) {
      [
        [appNames[(dayIndex + 0) % appNames.length], "09:05", 24 * 60 + (dayIndex % 4) * 300],
        [appNames[(dayIndex + 3) % appNames.length], "10:14", 18 * 60 + (dayIndex % 3) * 240],
        [appNames[(dayIndex + 1) % appNames.length], "11:03", 34 * 60 + (dayIndex % 5) * 180],
        [appNames[(dayIndex + 4) % appNames.length], "13:20", 42 * 60 + (dayIndex % 2) * 420],
        [appNames[(dayIndex + 2) % appNames.length], "15:08", 28 * 60 + (dayIndex % 6) * 150],
        [appNames[(dayIndex + 5) % appNames.length], "16:42", 16 * 60 + (dayIndex % 4) * 210]
      ].forEach(function (row) { addSession(day, row[0], row[1], row[2]); });
    });
    var domains = [
      ["developer.apple.com", 34, 6120], ["github.com", 52, 9180], ["obsidian.md", 19, 3840],
      ["linear.app", 28, 4560], ["vercel.com", 16, 3300], ["news.ycombinator.com", 22, 2760],
      ["figma.com", 14, 4920], ["docs.stripe.com", 9, 2100]
    ];
    var visits = [];
    domains.forEach(function (domain, i) {
      for (var v = 0; v < Math.min(7, domain[1]); v += 1) {
        var day = days[(i + v) % days.length];
        visits.push({ visit_time: day + "T" + String(8 + ((i + v) % 12)).padStart(2, "0") + ":" + String((i * 11 + v * 5) % 60).padStart(2, "0") + ":00", url: "https://" + domain[0] + "/", title: domain[0].split(".")[0] + " docs", domain: domain[0], browser: i % 2 ? "Safari" : "Arc" });
      }
    });
    var inputIntensity = [];
    days.forEach(function (day, dayIndex) {
      [8, 9, 10, 11, 14, 15, 16, 20].forEach(function (hour, pointIndex) {
        var morningBurst = hour >= 9 && hour <= 11 ? 220 : 90;
        var afternoonBurst = hour >= 14 && hour <= 16 ? 180 : 40;
        var cadence = ((dayIndex + 3) * (pointIndex + 5) * 37) % 360;
        inputIntensity.push({
          timestamp: day + "T" + String(hour).padStart(2, "0") + ":" + String((dayIndex * 7 + pointIndex * 11) % 60).padStart(2, "0") + ":00",
          keystrokes: morningBurst + afternoonBurst + cadence
        });
      });
    });

    var cursorBins = [];
    function addCursorField(screenId, widthBins, heightBins, centers, baseSamples) {
      for (var x = 0; x < widthBins; x += 1) {
        for (var y = 0; y < heightBins; y += 1) {
          var strongest = 0;
          centers.forEach(function (center, centerIndex) {
            var dx = x - center[0];
            var dy = y - center[1];
            var samples = Math.max(0, baseSamples - (dx * dx + dy * dy) * center[2] + ((x + 3) * (y + 5) + centerIndex * 19) % 31);
            strongest = Math.max(strongest, samples);
          });
          if (strongest > 10) cursorBins.push({ screen_id: screenId, bin_x: x, bin_y: y, samples: Math.round(strongest) });
        }
      }
    }
    addCursorField(1, 30, 18, [[7, 5, 3.2], [14, 8, 2.1], [23, 11, 2.8]], 180);
    addCursorField(2, 22, 14, [[6, 4, 3.4], [15, 8, 2.6]], 120);

    var inputApps = [
      { app_name: "Safari", bundle_id: "com.apple.Safari", clicks: 46, screen_id: 1, x: 660, y: 250 },
      { app_name: "Xcode", bundle_id: "com.apple.dt.Xcode", clicks: 39, screen_id: 1, x: 430, y: 310 },
      { app_name: "Figma", bundle_id: "com.figma.Desktop", clicks: 31, screen_id: 1, x: 760, y: 420 },
      { app_name: "Obsidian", bundle_id: "md.obsidian", clicks: 28, screen_id: 1, x: 340, y: 230 },
      { app_name: "Linear", bundle_id: "com.linear", clicks: 22, screen_id: 2, x: 390, y: 210 },
      { app_name: "Slack", bundle_id: "com.tinyspeck.slackmacgap", clicks: 20, screen_id: 2, x: 520, y: 260 },
      { app_name: "Mail", bundle_id: "com.apple.mail", clicks: 15, screen_id: 2, x: 250, y: 180 },
      { app_name: "Terminal", bundle_id: "com.apple.Terminal", clicks: 12, screen_id: 1, x: 520, y: 500 },
      { app_name: "Messages", bundle_id: "com.apple.MobileSMS", clicks: 9, screen_id: 2, x: 450, y: 120 }
    ];
    var mouseEvents = [];
    inputApps.forEach(function (app, appIndex) {
      for (var clickIndex = 0; clickIndex < app.clicks; clickIndex += 1) {
        var day = days[(appIndex * 2 + clickIndex) % days.length];
        var hour = 8 + ((appIndex + clickIndex) % 14);
        var minute = (appIndex * 13 + clickIndex * 7) % 60;
        var offsetX = ((clickIndex % 7) - 3) * 18;
        var offsetY = (((clickIndex * 2) % 7) - 3) * 14;
        mouseEvents.push({
          timestamp: day + "T" + String(hour).padStart(2, "0") + ":" + String(minute).padStart(2, "0") + ":00",
          bundle_id: app.bundle_id,
          app_name: app.app_name,
          kind: 1,
          button: clickIndex % 9 === 0 ? 1 : 0,
          x: Math.max(8, app.x + offsetX),
          y: Math.max(8, app.y + offsetY),
          screen_id: app.screen_id,
          scroll_dx: 0,
          scroll_dy: 0
        });
        if (clickIndex % 3 === 0) {
          mouseEvents.push({
            timestamp: day + "T" + String(hour).padStart(2, "0") + ":" + String((minute + 1) % 60).padStart(2, "0") + ":00",
            bundle_id: app.bundle_id,
            app_name: app.app_name,
            kind: 3,
            button: 0,
            x: Math.max(8, app.x + offsetX + 12),
            y: Math.max(8, app.y + offsetY + 10),
            screen_id: app.screen_id,
            scroll_dx: 0,
            scroll_dy: -120 - (clickIndex % 5) * 40
          });
        }
        if (clickIndex % 5 === 0) {
          mouseEvents.push({
            timestamp: day + "T" + String(hour).padStart(2, "0") + ":" + String((minute + 2) % 60).padStart(2, "0") + ":00",
            bundle_id: app.bundle_id,
            app_name: app.app_name,
            kind: 0,
            button: 0,
            x: Math.max(8, app.x + offsetX + 24),
            y: Math.max(8, app.y + offsetY + 18),
            screen_id: app.screen_id,
            scroll_dx: 0,
            scroll_dy: 0
          });
        }
      }
    });
    var rawKeyApps = [appByName.Obsidian, appByName.Xcode, appByName.Terminal, appByName.Slack, appByName.Linear].filter(Boolean);
    var rawKeyChars = "timemdvisualizationfocusreviewbuildship";
    var rawKeys = [];
    for (var keyIndex = 0; keyIndex < 140; keyIndex += 1) {
      var keyApp = rawKeyApps[keyIndex % rawKeyApps.length];
      var keyDay = days[Math.floor(keyIndex / 10) % days.length];
      rawKeys.push({
        timestamp: keyDay + "T" + String(9 + (keyIndex % 10)).padStart(2, "0") + ":" + String((keyIndex * 4) % 60).padStart(2, "0") + ":00",
        bundle_id: keyApp.bundle_id,
        app_name: keyApp.app_name,
        key_code: 4 + (keyIndex % 28),
        modifiers: keyIndex % 11 === 0 ? 8 : keyIndex % 4,
        char: rawKeyChars[keyIndex % rawKeyChars.length],
        is_word_boundary: keyIndex % 6 === 0 ? 1 : 0,
        secure_input: 0
      });
    }
    var contextSwitches = [];
    days.forEach(function (day, i) {
      [9, 10, 11, 14, 15, 16].forEach(function (hour, j) {
        contextSwitches.push({ date: day, hour: hour, switch_count: 3 + ((i * 5 + j * 7) % 24) });
      });
    });
    var transitionPairs = [
      ["com.apple.dt.Xcode", "md.obsidian", 34], ["md.obsidian", "com.apple.dt.Xcode", 29],
      ["com.apple.Safari", "com.apple.Terminal", 25], ["com.apple.Terminal", "com.apple.Safari", 21],
      ["com.tinyspeck.slackmacgap", "com.apple.Safari", 18], ["com.apple.Safari", "com.tinyspeck.slackmacgap", 16],
      ["com.figma.Desktop", "md.obsidian", 11], ["com.linear", "com.tinyspeck.slackmacgap", 9]
    ];
    var transitionTotal = transitionPairs.reduce(function (sum, row) { return sum + row[2]; }, 0);
    var appTransitions = transitionPairs.map(function (row) { return { from_app: row[0], to_app: row[1], count: row[2], percentage: Math.round(row[2] / transitionTotal * 1000) / 10 }; });
    var focusBlocks = days.filter(function (_day, i) { return i % 3 !== 1; }).map(function (day, i) {
      return { start_time: day + "T09:15:00", end_time: day + "T10:35:00", duration_seconds: 4800 + (i % 3) * 900, app_name: i % 2 ? "Obsidian" : "Xcode", category: i % 2 ? "Productivity" : "Developer Tools", interruptions: i % 3 };
    });
    var periodComparison = [
      { metric: "current_total_seconds", value: 171720 },
      { metric: "previous_total_seconds", value: 154800 },
      { metric: "percent_change", value: 10.9 },
      { metric: "current_apps_used", value: appCatalog.length },
      { metric: "previous_apps_used", value: 11 },
      { metric: "app_delta:Xcode", value: 18.4 },
      { metric: "app_delta:Obsidian", value: 14.2 },
      { metric: "app_delta:Slack", value: -11.8 },
      { metric: "app_delta:Mail", value: -22.5 }
    ];
    var dailyMatrix = [];
    var dayWeights = days.map(function (_day, i) { return 0.62 + (Math.sin(i / 1.8) + 1) * 0.18 + (i % 4) * 0.08; });
    var dayWeightTotal = dayWeights.reduce(function (sum, value) { return sum + value; }, 0);
    days.forEach(function (day, i) {
      appCatalog.forEach(function (app, appIndex) {
        var jitter = 0.82 + (((i + 2) * (appIndex + 3)) % 7) * 0.055;
        var seconds = Math.max(60, Math.round(app.total_seconds * dayWeights[i] / dayWeightTotal * jitter));
        dailyMatrix.push({
          date: day,
          hour: 9 + (appIndex % 9),
          app_name: app.app_name,
          category: app.category,
          total_seconds: seconds
        });
      });
    });

    function section(name, displayName, headers, rows) { return { name: name, displayName: displayName, headers: headers, rows: rows }; }
    return {
      sourcePath: "sample/time.md-export.json",
      sourceFormat: "json",
      metadata: { title: "time.md sample export", dateRangeStart: new Date(days[0] + "T00:00:00"), dateRangeEnd: new Date(days[days.length - 1] + "T23:59:59") },
      sections: [
        section("summary", "Summary", ["metric", "value"], [{ metric: "total_seconds", value: apps.reduce(function (sum, a) { return sum + a.total_seconds; }, 0) }]),
        section("apps", "Top Apps", ["app_name", "category", "bundle_id", "total_seconds", "session_count"], apps),
        section("categories", "Categories", ["category", "total_seconds"], cats),
        section("trend", "Trend", ["date", "total_seconds"], trend),
        section("heatmap", "Heatmap", ["weekday", "hour", "total_seconds"], heatmap),
        section("sessions", "Sessions", ["app_name", "category", "bundle_id", "start_time", "end_time", "duration_seconds"], sessions),
        section("context_switches", "Context Switches", ["date", "hour", "switch_count"], contextSwitches),
        section("app_transitions", "App Transitions", ["from_app", "to_app", "count", "percentage"], appTransitions),
        section("focus_blocks", "Focus Blocks", ["start_time", "end_time", "duration_seconds", "app_name", "category", "interruptions"], focusBlocks),
        section("period_comparison", "Period Comparison", ["metric", "value"], periodComparison),
        section("daily_matrix", "Daily Matrix", ["date", "hour", "app_name", "category", "total_seconds"], dailyMatrix),
        section("browsing_history", "Browsing History", ["visit_time", "url", "title", "domain", "browser"], visits),
        section("top_domains", "Top Domains", ["domain", "visit_count", "total_duration_seconds", "last_visit_time"], domains.map(function (d, i) { return { domain: d[0], visit_count: d[1], total_duration_seconds: d[2], last_visit_time: days[days.length - 1 - (i % 5)] + "T18:00:00" }; })),
        section("input_typing_intensity", "Typing Intensity", ["timestamp", "keystrokes"], inputIntensity),
        section("input_cursor_heatmap", "Cursor Heatmap", ["screen_id", "bin_x", "bin_y", "samples"], cursorBins),
        section("input_top_keys", "Top Keys", ["key_code", "key_label", "count"], ["⌘", "Space", "E", "T", "I", "Return", "S", "A", "Backspace", "⇧", "P", "L", "N", "→", "Esc"].map(function (key, i) { return { key_code: i + 1, key_label: key, count: 1160 - i * 58 }; })),
        section("input_top_words", "Top Words", ["word", "count"], ["project", "focus", "review", "today", "screen", "time", "build", "ship", "notes", "deep", "timeline", "lane", "input", "release", "mock", "data"].map(function (word, i) { return { word: word, count: 126 - i * 6 }; })),
        section("input_raw_keystrokes", "Raw Keystrokes", ["timestamp", "bundle_id", "app_name", "key_code", "modifiers", "char", "is_word_boundary", "secure_input"], rawKeys),
        section("input_raw_mouse_events", "Raw Mouse Events", ["timestamp", "bundle_id", "app_name", "kind", "button", "x", "y", "screen_id", "scroll_dx", "scroll_dy"], mouseEvents)
      ]
    };
  }

  function installObsidianDomHelpers() {
    window.activeWindow = window;
    window.activeDocument = document;
    function applyCreateOptions(el, options) {
      if (!options) return;
      if (typeof options === "string") { el.className = options; return; }
      if (options.cls) el.className = Array.isArray(options.cls) ? options.cls.join(" ") : options.cls;
      if (options.text !== undefined) el.textContent = String(options.text);
      if (options.attr) Object.keys(options.attr).forEach(function (key) { el.setAttribute(key, String(options.attr[key])); });
    }
    HTMLElement.prototype.empty = HTMLElement.prototype.empty || function () { this.replaceChildren(); };
    HTMLElement.prototype.createDiv = HTMLElement.prototype.createDiv || function (options) { var el = document.createElement("div"); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.createSpan = HTMLElement.prototype.createSpan || function (options) { var el = document.createElement("span"); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.createEl = HTMLElement.prototype.createEl || function (tag, options) { var el = document.createElement(tag); applyCreateOptions(el, options); this.appendChild(el); return el; };
    HTMLElement.prototype.addClass = HTMLElement.prototype.addClass || function (className) { String(className || "").split(/\s+/).filter(Boolean).forEach(this.classList.add.bind(this.classList)); };
    HTMLElement.prototype.removeClass = HTMLElement.prototype.removeClass || function (className) { String(className || "").split(/\s+/).filter(Boolean).forEach(this.classList.remove.bind(this.classList)); };
    Element.prototype.setText = Element.prototype.setText || function (text) { this.textContent = String(text); return this; };
    Element.prototype.setAttr = Element.prototype.setAttr || function (name, value) { this.setAttribute(name, String(value)); return this; };
  }

  function findViz(id) { return visualizations.find(function (item) { return item.id === id; }) || visualizations[0]; }
  function filteredVisualizations() { return state.dataFilter === "all" ? visualizations : visualizations.filter(function (item) { return item.category === state.dataFilter; }); }
  function slugToKey(slugs, slug) { return Object.keys(slugs).find(function (key) { return slugs[key] === slug; }); }

  function readRouteState() {
    var parts = window.location.pathname.split("/").filter(Boolean);
    var idx = parts.indexOf("visualizations");
    if (idx === -1 || parts.length <= idx + 1) return;
    var dataFilter = slugToKey(dataFilterSlugs, parts[idx + 1]);
    var vizId = parts[idx + 2];
    var color = slugToKey(colorSchemeSlugs, parts[idx + 3]);
    if (dataFilter) state.dataFilter = dataFilter;
    if (vizId && findViz(vizId)) state.visualization = vizId;
    if (color) state.colorScheme = color;
  }

  function saveState() {
    try { localStorage.setItem(storageKey, JSON.stringify(state)); } catch (_error) {}
  }

  function loadState() {
    try {
      var saved = JSON.parse(localStorage.getItem(storageKey) || "{}");
      if (saved && typeof saved === "object") Object.assign(state, saved);
    } catch (_error) {}
    if (!state.params || typeof state.params !== "object") state.params = {};
    readRouteState();
  }

  function pagePath(vizItem, dataFilter, colorScheme) {
    return "/visualizations/" + dataFilterSlugs[dataFilter] + "/" + vizItem.id + "/" + colorSchemeSlugs[colorScheme] + "/";
  }

  function syncRoute(vizItem) {
    if (!history.replaceState) return;
    var next = pagePath(vizItem, state.dataFilter, state.colorScheme);
    if (window.location.pathname !== next) history.replaceState(null, "", next);
  }

  function syncControls() {
    app.dataFilter.value = state.dataFilter;
    app.colorScheme.value = state.colorScheme;
    fillVizSelect();
    app.vizSelect.value = state.visualization;
    app.themeLabel.textContent = colorSchemeOptions.find(function (p) { return p.id === state.colorScheme; })?.label || "Theme";
    Array.from(app.themeOptions.querySelectorAll("button")).forEach(function (button) { button.setAttribute("aria-pressed", String(button.dataset.palette === state.colorScheme)); });
  }

  function fillVizSelect() {
    var selected = state.visualization;
    var items = filteredVisualizations();
    if (!items.some(function (item) { return item.id === selected; })) {
      selected = items[0]?.id || visualizations[0].id;
      state.visualization = selected;
    }
    app.vizSelect.innerHTML = "";
    items.forEach(function (item) {
      var optionEl = document.createElement("option");
      optionEl.value = item.id;
      optionEl.textContent = item.label;
      app.vizSelect.appendChild(optionEl);
    });
  }

  function renderThemePicker() {
    app.themeOptions.innerHTML = "";
    colorSchemeOptions.forEach(function (item) {
      var button = document.createElement("button");
      button.type = "button";
      button.className = "theme-palette-button";
      button.dataset.palette = item.id;
      button.title = item.description;
      button.setAttribute("aria-label", item.label + " palette");
      button.innerHTML = '<span class="theme-palette-swatch" aria-hidden="true"><span></span><span></span><span></span></span>';
      button.style.setProperty("--palette-accent", item.colors[0]);
      button.style.setProperty("--palette-secondary", item.colors[1]);
      button.style.setProperty("--palette-danger", item.colors[2]);
      button.addEventListener("click", function () {
        state.colorScheme = item.id;
        render();
      });
      app.themeOptions.appendChild(button);
    });
  }

  function editableParamNames(vizItem) {
    var docs = visualizationDocs[vizItem.id] || doc(vizItem.description, "The selected time.md export sections.", []);
    var names = [];
    Object.keys(vizItem.config || {}).forEach(function (key) {
      if (key !== "view" && key !== "colorScheme" && parameterEditors[key]) names.push(key);
    });
    (docs.options || []).forEach(function (opt) {
      if (parameterEditors[opt.name]) names.push(opt.name);
    });
    if (vizItem.config.view === "overview") names.push("date");
    names.push("title", "bare");
    return parameterOrder.filter(function (key) { return names.includes(key); }).filter(function (key, index, arr) { return arr.indexOf(key) === index; });
  }

  function getParamOverrides(vizId) {
    if (!state.params || typeof state.params !== "object") state.params = {};
    if (!state.params[vizId] || typeof state.params[vizId] !== "object") state.params[vizId] = {};
    return state.params[vizId];
  }

  function isEmptyConfigValue(value) {
    return value === undefined || value === null || value === "" || (Array.isArray(value) && value.length === 0);
  }

  function serializeConfigValue(value) {
    if (Array.isArray(value)) return value.join(", ");
    return String(value);
  }

  function currentConfig(vizItem) {
    var config = Object.assign({}, vizItem.config);
    var overrides = (state.params && state.params[vizItem.id]) || {};
    Object.keys(overrides).forEach(function (key) {
      var value = overrides[key];
      if (isEmptyConfigValue(value)) delete config[key];
      else config[key] = value;
    });
    return config;
  }

  function currentParamValue(vizItem, key) {
    var config = currentConfig(vizItem);
    if (config[key] !== undefined) return config[key];
    if (parameterEditors[key] && parameterEditors[key].defaultValue !== undefined) return parameterEditors[key].defaultValue;
    return "";
  }

  function updateParam(vizItem, key, value) {
    getParamOverrides(vizItem.id)[key] = value;
    render();
  }

  function resetParams(vizItem) {
    if (state.params) delete state.params[vizItem.id];
    render();
  }

  function configToBlock(config) {
    var preferred = ["view", "metric", "title", "sections", "days", "date", "limit", "height", "tab", "browser", "groupBy", "format", "stats", "legend", "label", "bare", "colorScheme"];
    var keys = preferred.filter(function (key) { return !isEmptyConfigValue(config[key]); });
    Object.keys(config).forEach(function (key) { if (!keys.includes(key) && !isEmptyConfigValue(config[key])) keys.push(key); });
    return "```timemd\n" + keys.map(function (key) { return key + ": " + serializeConfigValue(config[key]); }).join("\n") + "\n```";
  }

  function normalizeChecklistValue(value, editor) {
    if (Array.isArray(value)) return value;
    if (typeof value === "string" && value.trim()) return value.split(",").map(function (item) { return item.trim(); }).filter(Boolean);
    return (editor.defaultValue || []).slice();
  }

  function renderParameterControl(vizItem, grid, editor) {
    if (editor.type === "boolean") {
      var field = document.createElement("div");
      field.className = "parameter-field parameter-boolean-field";
      field.innerHTML = '<span>' + escapeHtml(editor.label) + '</span><small>' + escapeHtml(editor.description) + '</small>';
      var toggle = document.createElement("label");
      toggle.className = "parameter-boolean-control";
      var checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.checked = Boolean(currentParamValue(vizItem, editor.name));
      var switchEl = document.createElement("span");
      switchEl.className = "parameter-boolean-switch";
      var valueEl = document.createElement("span");
      valueEl.className = "parameter-boolean-value";
      valueEl.textContent = checkbox.checked ? "Enabled" : "Disabled";
      checkbox.addEventListener("change", function () {
        valueEl.textContent = checkbox.checked ? "Enabled" : "Disabled";
        updateParam(vizItem, editor.name, checkbox.checked);
      });
      toggle.appendChild(checkbox);
      toggle.appendChild(switchEl);
      toggle.appendChild(valueEl);
      field.appendChild(toggle);
      grid.appendChild(field);
      return;
    }

    if (editor.type === "checklist") {
      var fieldset = document.createElement("fieldset");
      fieldset.className = "parameter-field parameter-checklist";
      fieldset.innerHTML = '<legend>' + escapeHtml(editor.label) + '</legend><p>' + escapeHtml(editor.description) + '</p>';
      var selected = normalizeChecklistValue(currentParamValue(vizItem, editor.name), editor);
      var choices = document.createElement("div");
      choices.className = "parameter-checklist-options";
      (editor.options || []).forEach(function (choice) {
        var item = document.createElement("label");
        item.className = "parameter-check";
        var input = document.createElement("input");
        input.type = "checkbox";
        input.value = choice;
        input.checked = selected.includes(choice);
        input.addEventListener("change", function () {
          var next = Array.from(choices.querySelectorAll("input:checked")).map(function (el) { return el.value; });
          updateParam(vizItem, editor.name, next);
        });
        item.appendChild(input);
        item.appendChild(document.createTextNode(choice));
        choices.appendChild(item);
      });
      fieldset.appendChild(choices);
      grid.appendChild(fieldset);
      return;
    }

    var label = document.createElement("label");
    label.className = "parameter-field";
    label.innerHTML = '<span>' + escapeHtml(editor.label) + '</span><small>' + escapeHtml(editor.description) + '</small>';
    var control;
    if (editor.type === "select") {
      control = document.createElement("select");
      (editor.options || []).forEach(function (choice) {
        var optionEl = document.createElement("option");
        optionEl.value = choice;
        optionEl.textContent = choice;
        control.appendChild(optionEl);
      });
      control.value = currentParamValue(vizItem, editor.name);
      control.addEventListener("change", function () { updateParam(vizItem, editor.name, control.value); });
    } else {
      control = document.createElement("input");
      control.type = editor.type === "number" ? "number" : "text";
      if (editor.placeholder) control.placeholder = editor.placeholder;
      if (editor.min !== undefined) control.min = editor.min;
      if (editor.max !== undefined) control.max = editor.max;
      if (editor.step !== undefined) control.step = editor.step;
      control.value = currentParamValue(vizItem, editor.name);
      control.addEventListener("change", function () {
        var value = control.value;
        if (editor.type === "number") value = value === "" ? "" : Number(value);
        updateParam(vizItem, editor.name, value);
      });
    }
    label.appendChild(control);
    grid.appendChild(label);
  }

  function renderParamEditor(vizItem) {
    if (!app.params) return;
    var names = editableParamNames(vizItem);
    app.params.innerHTML = "";
    app.params.hidden = names.length === 0;
    if (names.length === 0) return;

    var header = document.createElement("div");
    header.className = "parameter-panel-header";
    header.innerHTML = '<div><span class="eyebrow">Live parameters</span><h3>Edit this visualization</h3><p>Change the supported timemd block parameters and the preview plus generated code update together.</p></div>';
    var reset = document.createElement("button");
    reset.type = "button";
    reset.className = "button button-secondary parameter-reset";
    reset.textContent = "Reset";
    reset.addEventListener("click", function () { resetParams(vizItem); });
    header.appendChild(reset);
    app.params.appendChild(header);

    var grid = document.createElement("div");
    grid.className = "parameter-grid";
    names.forEach(function (name) { renderParameterControl(vizItem, grid, parameterEditors[name]); });
    app.params.appendChild(grid);
  }

  function renderDocs(vizItem) {
    var docs = visualizationDocs[vizItem.id] || doc(vizItem.description, "The selected time.md export sections.", []);
    var options = commonOptions.concat(docs.options || []);
    app.docs.innerHTML = "";
    var header = document.createElement("div");
    header.className = "docs-header";
    header.innerHTML = '<span class="eyebrow">timemd code block docs</span><h3>' + escapeHtml(vizItem.label) + ' <code>' + escapeHtml(vizItem.config.view) + '</code></h3><p>' + escapeHtml(docs.summary) + '</p>';
    app.docs.appendChild(header);
    var meta = document.createElement("div");
    meta.className = "docs-meta";
    meta.innerHTML = '<div><span>Data source</span><strong>' + escapeHtml(docs.data) + '</strong></div><div><span>Category</span><strong>' + escapeHtml(categoryLabels[vizItem.category] || vizItem.category) + '</strong></div><div><span>Plugin view</span><strong>' + escapeHtml(vizItem.config.view) + '</strong></div><div><span>Palette</span><strong>' + escapeHtml(state.colorScheme) + '</strong></div>';
    app.docs.appendChild(meta);
    var section = document.createElement("section");
    section.className = "docs-section";
    section.innerHTML = '<h4>Supported block options</h4><div class="docs-table-wrap"><table class="docs-options"><thead><tr><th>Option</th><th>Values</th><th>Default</th><th>Description</th></tr></thead><tbody>' + options.map(function (opt) {
      return '<tr><th><code>' + escapeHtml(opt.name) + '</code></th><td>' + escapeHtml(opt.values) + '</td><td>' + escapeHtml(opt.defaultValue) + '</td><td>' + escapeHtml(opt.description) + '</td></tr>';
    }).join("") + '</tbody></table></div>';
    app.docs.appendChild(section);
  }

  function applyPalette() {
    // Keep palette selection scoped to the rendered timemd embed. The plugin
    // receives colorScheme in renderConfig below and applies the preset to the
    // visualization mount; the surrounding website keeps its own light/dark theme.
    if (app.root) app.root.dataset.vizPalette = state.colorScheme;
  }

  function render() {
    var plugin = window.TimeMdPluginVisualizations;
    if (!plugin) return;
    var available = filteredVisualizations();
    if (!available.some(function (item) { return item.id === state.visualization; })) {
      state.visualization = (available[0] || visualizations[0]).id;
    }
    var vizItem = findViz(state.visualization);
    state.visualization = vizItem.id;
    saveState();
    syncControls();
    syncRoute(vizItem);
    applyPalette();

    app.currentCategory.textContent = categoryLabels[vizItem.category] || vizItem.category;
    app.currentTitle.textContent = vizItem.label;
    app.currentDescription.textContent = vizItem.description;
    app.codeLabel.textContent = vizItem.id;
    renderParamEditor(vizItem);
    var renderConfig = Object.assign({}, currentConfig(vizItem), { colorScheme: state.colorScheme });
    app.code.textContent = configToBlock(renderConfig);
    app.html.hidden = false;
    app.html.innerHTML = "";
    app.canvas.hidden = true;
    app.error.hidden = true;
    app.stage.classList.add("is-html-stage");

    try {
      var mount = document.createElement("div");
      mount.className = "timemd-website-preview";
      app.html.appendChild(mount);
      store = store || plugin.createStore(sampleReport());
      plugin.renderEmbed(mount, store, renderConfig);
    } catch (error) {
      app.error.hidden = false;
      app.error.textContent = error && error.stack ? error.stack : String(error);
      console.error(error);
    }

    renderDocs(vizItem);
    app.reportIssue.href = "mailto:cody@isolated.tech?subject=" + encodeURIComponent("time.md visualization issue: " + vizItem.id) + "&body=" + encodeURIComponent("Visualization: " + vizItem.id + "\nView: " + vizItem.config.view + "\nPalette: " + state.colorScheme + "\nURL: " + location.href + "\n\nWhat looks off?\n");
  }

  function escapeHtml(value) {
    return String(value).replace(/[&<>'"]/g, function (char) { return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;" })[char]; });
  }

  function boot() {
    installObsidianDomHelpers();
    app = {
      root: document.querySelector("[data-viz-app]"),
      currentCategory: document.querySelector("[data-current-category]"),
      currentTitle: document.querySelector("[data-current-title]"),
      currentDescription: document.querySelector("[data-current-description]"),
      dataFilter: document.querySelector("[data-viz-data-filter]"),
      vizSelect: document.querySelector("[data-viz-select]"),
      colorScheme: document.querySelector("[data-viz-color-scheme]"),
      themeOptions: document.querySelector("[data-viz-theme-options]"),
      themeLabel: document.querySelector("[data-viz-theme-label]"),
      stage: document.querySelector("[data-stage]"),
      canvas: document.querySelector("[data-viz-canvas]"),
      html: document.querySelector("[data-viz-html]"),
      error: document.querySelector("[data-render-error]"),
      params: document.querySelector("[data-viz-params]"),
      docs: document.querySelector("[data-viz-docs]"),
      code: document.querySelector("[data-viz-code]"),
      codeLabel: document.querySelector("[data-code-label]"),
      reportIssue: document.querySelector("[data-report-issue]")
    };
    if (!app.root) return;
    loadState();
    renderThemePicker();
    app.dataFilter.addEventListener("change", function () { state.dataFilter = app.dataFilter.value; render(); });
    app.vizSelect.addEventListener("change", function () { state.visualization = app.vizSelect.value; render(); });
    app.colorScheme.addEventListener("change", function () { state.colorScheme = app.colorScheme.value; render(); });
    window.addEventListener("resize", function () { clearTimeout(resizeTimer); resizeTimer = setTimeout(render, 160); });
    document.querySelectorAll("[data-theme-option]").forEach(function (button) {
      button.addEventListener("click", function () { setTimeout(render, 0); });
    });
    render();
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot, { once: true });
  else boot();
})();
