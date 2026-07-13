import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import {
  allExportSections,
  exportFormatLabels,
  exportSectionLabels,
  generalExportSections,
  type ExportDateRange,
  type ExportFormat,
  type ExportMode,
  type ExportRangePreset,
  type ExportSection,
} from '../domain/exports';
import { allUsageSources, usageSourceLabels } from '../domain/usageFilters';
import { colors, radius, spacing, typography } from '../theme/geist';
import type { UsageSource } from '../types';
import { Button } from './Button';
import { Card } from './Card';
import { SectionHeader } from './SectionHeader';
import { Toggle } from './Toggle';

type ExportViewProps = {
  dateRange: ExportDateRange;
  exporting: boolean;
  format: ExportFormat;
  includeExcludedTargets: boolean;
  mode: ExportMode;
  onDateRangeChange: (range: ExportDateRange) => void;
  onExport: () => void;
  onFormatChange: (format: ExportFormat) => void;
  onIncludeExcludedTargetsChange: (value: boolean) => void;
  onModeChange: (mode: ExportMode) => void;
  onRangePresetChange: (preset: ExportRangePreset) => void;
  onSectionsChange: (sections: ExportSection[]) => void;
  onSourcesChange: (sources: UsageSource[]) => void;
  rangePreset: ExportRangePreset;
  sections: ExportSection[];
  sources: UsageSource[];
  summary: { fileName: string; exportedAtLabel: string; rows: number } | null;
};

const formats: ExportFormat[] = ['json', 'csv', 'yaml', 'markdown', 'obsidian'];
const modes: Array<{ key: ExportMode; label: string; detail: string }> = [
  { key: 'general', label: 'General', detail: 'Summary and trends' },
  { key: 'extensive', label: 'Extensive', detail: 'Every available section' },
  { key: 'custom', label: 'Custom', detail: 'Choose sections' },
];
const ranges: Array<{ key: ExportRangePreset; label: string }> = [
  { key: 'today', label: 'Today' },
  { key: 'week', label: 'Last 7 Days' },
  { key: 'month', label: 'Last 30 Days' },
  { key: 'year', label: 'Last Year' },
  { key: 'custom', label: 'Custom' },
];

function ChoiceChip({ label, selected, onPress }: { label: string; selected: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ selected }}
      onPress={onPress}
      style={({ pressed }) => [styles.chip, selected ? styles.chipSelected : null, pressed ? styles.pressed : null]}
    >
      <Text style={[styles.chipText, selected ? styles.chipTextSelected : null]}>{label}</Text>
    </Pressable>
  );
}

export function ExportView(props: ExportViewProps) {
  function selectMode(mode: ExportMode) {
    props.onModeChange(mode);
    if (mode === 'general') props.onSectionsChange(generalExportSections);
    if (mode === 'extensive') props.onSectionsChange(allExportSections);
  }

  function toggleSource(source: UsageSource) {
    const selected = props.sources.includes(source);
    if (selected && props.sources.length === 1) return;
    props.onSourcesChange(allUsageSources.filter((item) => item === source ? !selected : props.sources.includes(item)));
  }

  function toggleSection(section: ExportSection) {
    const selected = props.sections.includes(section);
    if (selected && props.sections.length === 1) return;
    props.onModeChange('custom');
    props.onSectionsChange(allExportSections.filter((item) => item === section ? !selected : props.sections.includes(item)));
  }

  const availableSectionCount = props.sections.filter((section) => section !== 'hourlyActivity' || props.sources.includes('mobile')).length;

  return (
    <>
      <Card style={styles.introCard}>
        <SectionHeader
          eyebrow="Export"
          title="Take Your Time With You"
          description="Create a private, portable export with the exact date range, sources, sections, and file format you need."
        />
        <View style={styles.privacyNote}>
          <Text style={styles.privacyTitle}>Local by default</Text>
          <Text style={styles.body}>Files are created on this device and only leave when you choose where to share them. Sync credentials are never included.</Text>
        </View>
      </Card>

      <Card>
        <SectionHeader eyebrow="1 · Range" title="Choose a Time Period" description="Export today, a recent window, or an exact custom date range." />
        <View style={styles.chipRow}>
          {ranges.map((range) => <ChoiceChip key={range.key} label={range.label} selected={props.rangePreset === range.key} onPress={() => props.onRangePresetChange(range.key)} />)}
        </View>
        {props.rangePreset === 'custom' ? (
          <View style={styles.dateRow}>
            <View style={styles.dateField}>
              <Text style={styles.fieldLabel}>Start date</Text>
              <TextInput
                accessibilityLabel="Export start date"
                autoCapitalize="none"
                keyboardType="numbers-and-punctuation"
                onChangeText={(startDay) => props.onDateRangeChange({ ...props.dateRange, startDay })}
                placeholder="YYYY-MM-DD"
                style={styles.input}
                value={props.dateRange.startDay}
              />
            </View>
            <View style={styles.dateField}>
              <Text style={styles.fieldLabel}>End date</Text>
              <TextInput
                accessibilityLabel="Export end date"
                autoCapitalize="none"
                keyboardType="numbers-and-punctuation"
                onChangeText={(endDay) => props.onDateRangeChange({ ...props.dateRange, endDay })}
                placeholder="YYYY-MM-DD"
                style={styles.input}
                value={props.dateRange.endDay}
              />
            </View>
          </View>
        ) : null}
      </Card>

      <Card>
        <SectionHeader eyebrow="2 · Sources" title="Select Devices and Browsing" description="Choose Mac, Web, Mobile, or any combination. Only selected sources contribute to totals and rows." />
        <View style={styles.optionList}>
          {allUsageSources.map((source) => {
            const selected = props.sources.includes(source);
            return (
              <View key={source} style={styles.optionRow}>
                <View style={[styles.sourceIcon, styles[`${source}Icon`]]}><Text style={styles.sourceIconText}>{source === 'mac' ? '⌘' : source === 'web' ? 'www' : '▯'}</Text></View>
                <View style={styles.optionCopy}>
                  <Text style={styles.optionTitle}>{usageSourceLabels[source]}</Text>
                  <Text style={styles.body}>{source === 'mac' ? 'Desktop app activity from synced Mac snapshots' : source === 'web' ? 'Browser apps, domains, and imported history' : 'Phone and tablet Screen Time activity'}</Text>
                </View>
                <Toggle accessibilityLabel={`Include ${usageSourceLabels[source]} in export`} value={selected} onValueChange={() => toggleSource(source)} />
              </View>
            );
          })}
        </View>
      </Card>

      <Card>
        <SectionHeader eyebrow="3 · Detail" title="Choose What to Include" description="Start with a useful preset or build a custom export section by section." />
        <View style={styles.modeGrid}>
          {modes.map((mode) => (
            <Pressable key={mode.key} accessibilityRole="button" accessibilityState={{ selected: props.mode === mode.key }} onPress={() => selectMode(mode.key)} style={[styles.modeCard, props.mode === mode.key ? styles.modeCardSelected : null]}>
              <Text style={[styles.modeTitle, props.mode === mode.key ? styles.modeTitleSelected : null]}>{mode.label}</Text>
              <Text style={styles.modeDetail}>{mode.detail}</Text>
            </Pressable>
          ))}
        </View>
        <View style={styles.sectionGrid}>
          {allExportSections.map((section) => {
            const selected = props.sections.includes(section);
            const unavailable = section === 'hourlyActivity' && !props.sources.includes('mobile');
            return (
              <Pressable
                key={section}
                accessibilityRole="checkbox"
                accessibilityState={{ checked: selected && !unavailable, disabled: unavailable }}
                disabled={unavailable}
                onPress={() => toggleSection(section)}
                style={[styles.sectionRow, unavailable ? styles.unavailable : null]}
              >
                <View style={[styles.checkbox, selected && !unavailable ? styles.checkboxSelected : null]}><Text style={styles.checkmark}>{selected && !unavailable ? '✓' : ''}</Text></View>
                <Text style={styles.sectionLabel}>{exportSectionLabels[section]}</Text>
              </Pressable>
            );
          })}
        </View>
        <View style={styles.includeRow}>
          <View style={styles.optionCopy}>
            <Text style={styles.optionTitle}>Include excluded activity</Text>
            <Text style={styles.body}>Also export apps and sites you turned off in Activity.</Text>
          </View>
          <Toggle accessibilityLabel="Include excluded activity" value={props.includeExcludedTargets} onValueChange={props.onIncludeExcludedTargetsChange} />
        </View>
      </Card>

      <Card>
        <SectionHeader eyebrow="4 · Format" title="Choose a File Type" description="Use structured data for analysis or a readable document for notes and archives." />
        <View style={styles.chipRow}>
          {formats.map((format) => <ChoiceChip key={format} label={exportFormatLabels[format]} selected={props.format === format} onPress={() => props.onFormatChange(format)} />)}
        </View>
        <View style={styles.exportSummary}>
          <Text style={styles.exportSummaryTitle}>{props.sources.map((source) => usageSourceLabels[source]).join(' + ')}</Text>
          <Text style={styles.body}>{props.dateRange.startDay} – {props.dateRange.endDay} · {availableSectionCount} section{availableSectionCount === 1 ? '' : 's'} · {exportFormatLabels[props.format]}</Text>
        </View>
        <Button disabled={props.exporting} onPress={props.onExport} style={styles.exportButton}>
          {props.exporting ? 'Preparing Export…' : `Export ${exportFormatLabels[props.format]}`}
        </Button>
        {props.summary ? (
          <View style={styles.completedBox}>
            <Text style={styles.completedTitle}>Last export · {props.summary.exportedAtLabel}</Text>
            <Text numberOfLines={2} style={styles.body}>{props.summary.fileName} · {props.summary.rows} data rows</Text>
          </View>
        ) : null}
      </Card>
    </>
  );
}

const styles = StyleSheet.create({
  introCard: { gap: spacing[4] },
  privacyNote: { borderRadius: radius.sm, backgroundColor: colors.green100, padding: spacing[4], gap: spacing[1] },
  privacyTitle: { ...typography.heading14, color: colors.green700 },
  body: { ...typography.copy13, color: colors.secondary },
  chipRow: { marginTop: spacing[4], flexDirection: 'row', flexWrap: 'wrap', gap: spacing[2] },
  chip: { minHeight: 38, justifyContent: 'center', borderRadius: radius.full, borderWidth: 1, borderColor: colors.grayAlpha200, paddingHorizontal: spacing[3], backgroundColor: colors.background100 },
  chipSelected: { backgroundColor: colors.gray1000, borderColor: colors.gray1000 },
  chipText: { ...typography.button14, color: colors.primary },
  chipTextSelected: { color: colors.background100 },
  pressed: { opacity: 0.7 },
  dateRow: { flexDirection: 'row', gap: spacing[3], marginTop: spacing[4] },
  dateField: { flex: 1, gap: spacing[2] },
  fieldLabel: { ...typography.label13, color: colors.primary, fontWeight: '600' },
  input: { minHeight: 46, borderWidth: 1, borderColor: colors.grayAlpha400, borderRadius: radius.sm, paddingHorizontal: spacing[3], backgroundColor: colors.background100, ...typography.label14, color: colors.primary },
  optionList: { marginTop: spacing[4], gap: spacing[2] },
  optionRow: { flexDirection: 'row', alignItems: 'center', gap: spacing[3], borderWidth: 1, borderColor: colors.grayAlpha200, borderRadius: radius.md, padding: spacing[3] },
  optionCopy: { flex: 1, gap: spacing[1] },
  optionTitle: { ...typography.heading14, color: colors.primary },
  sourceIcon: { width: 40, height: 40, alignItems: 'center', justifyContent: 'center', borderRadius: radius.sm },
  macIcon: { backgroundColor: colors.purple100 },
  webIcon: { backgroundColor: colors.blue100 },
  mobileIcon: { backgroundColor: colors.green100 },
  sourceIconText: { ...typography.label12, fontWeight: '700', color: colors.primary },
  modeGrid: { flexDirection: 'row', gap: spacing[2], marginTop: spacing[4] },
  modeCard: { flex: 1, minHeight: 72, borderWidth: 1, borderColor: colors.grayAlpha200, borderRadius: radius.sm, padding: spacing[3], gap: spacing[1] },
  modeCardSelected: { borderColor: colors.blue700, backgroundColor: colors.blue100 },
  modeTitle: { ...typography.heading14, color: colors.primary },
  modeTitleSelected: { color: colors.blue700 },
  modeDetail: { ...typography.label12, color: colors.secondary },
  sectionGrid: { marginTop: spacing[4], flexDirection: 'row', flexWrap: 'wrap', gap: spacing[2] },
  sectionRow: { width: '48%', flexDirection: 'row', alignItems: 'center', gap: spacing[2], minHeight: 40 },
  unavailable: { opacity: 0.4 },
  checkbox: { width: 22, height: 22, alignItems: 'center', justifyContent: 'center', borderWidth: 1, borderColor: colors.grayAlpha500, borderRadius: 5, backgroundColor: colors.background100 },
  checkboxSelected: { backgroundColor: colors.blue700, borderColor: colors.blue700 },
  checkmark: { color: colors.background100, fontSize: 14, fontWeight: '700' },
  sectionLabel: { ...typography.label13, color: colors.primary, flex: 1 },
  includeRow: { marginTop: spacing[4], paddingTop: spacing[4], borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: colors.grayAlpha200, flexDirection: 'row', alignItems: 'center', gap: spacing[3] },
  exportSummary: { marginTop: spacing[4], borderRadius: radius.sm, backgroundColor: colors.gray100, padding: spacing[4], gap: spacing[1] },
  exportSummaryTitle: { ...typography.heading14, color: colors.primary },
  exportButton: { marginTop: spacing[3] },
  completedBox: { marginTop: spacing[3], borderLeftWidth: 2, borderLeftColor: colors.green700, paddingLeft: spacing[3], gap: spacing[1] },
  completedTitle: { ...typography.label13, fontWeight: '600', color: colors.green700 },
});
