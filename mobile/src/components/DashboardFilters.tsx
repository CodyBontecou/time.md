import { Pressable, StyleSheet, Text, View } from 'react-native';
import {
  allUsageSources,
  usageRangeLabels,
  usageSourceLabels,
} from '../domain/usageFilters';
import { colors, radius, spacing, typography } from '../theme/geist';
import type { UsageRange, UsageSource } from '../types';

type DashboardFiltersProps = {
  range: UsageRange;
  selectedSources: ReadonlySet<UsageSource>;
  onRangeChange: (range: UsageRange) => void;
  onSelectAllSources: () => void;
  onToggleSource: (source: UsageSource) => void;
};

const ranges: UsageRange[] = ['day', 'week', 'month', 'year'];

export function DashboardFilters({
  range,
  selectedSources,
  onRangeChange,
  onSelectAllSources,
  onToggleSource,
}: DashboardFiltersProps) {
  const allSelected = allUsageSources.every((source) => selectedSources.has(source));

  return (
    <View style={styles.container}>
      <View style={styles.filterGroup}>
        <Text style={styles.label}>TIME RANGE</Text>
        <View style={styles.segmentedRow}>
          {ranges.map((option) => {
            const selected = range === option;
            return (
              <Pressable
                key={option}
                accessibilityRole="button"
                accessibilityLabel={usageRangeLabels[option]}
                accessibilityState={{ selected }}
                onPress={() => onRangeChange(option)}
                style={({ pressed }) => [
                  styles.segment,
                  selected ? styles.segmentSelected : null,
                  pressed ? styles.pressed : null,
                ]}
              >
                <Text style={[styles.segmentText, selected ? styles.segmentTextSelected : null]}>
                  {option.charAt(0).toUpperCase() + option.slice(1)}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={styles.filterGroup}>
        <Text style={styles.label}>SOURCES</Text>
        <View style={styles.sourceRow}>
          <SourceChip label="All" selected={allSelected} onPress={onSelectAllSources} />
          {allUsageSources.map((source) => (
            <SourceChip
              key={source}
              label={usageSourceLabels[source]}
              selected={!allSelected && selectedSources.has(source)}
              onPress={() => onToggleSource(source)}
            />
          ))}
        </View>
      </View>
    </View>
  );
}

function SourceChip({ label, selected, onPress }: { label: string; selected: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={`${label} source`}
      accessibilityState={{ selected }}
      onPress={onPress}
      style={({ pressed }) => [
        styles.sourceChip,
        selected ? styles.sourceChipSelected : null,
        pressed ? styles.pressed : null,
      ]}
    >
      <View style={[styles.sourceDot, selected ? styles.sourceDotSelected : null]} />
      <Text style={[styles.sourceText, selected ? styles.sourceTextSelected : null]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  container: {
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.md,
    backgroundColor: colors.background100,
    padding: spacing[4],
    gap: spacing[4],
  },
  filterGroup: {
    gap: spacing[2],
  },
  label: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 10,
    fontWeight: '700',
    letterSpacing: 0.9,
  },
  segmentedRow: {
    flexDirection: 'row',
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.sm,
    backgroundColor: colors.background200,
    padding: 3,
    gap: 3,
  },
  segment: {
    flex: 1,
    minHeight: 36,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: 4,
  },
  segmentSelected: {
    backgroundColor: colors.gray1000,
  },
  segmentText: {
    ...typography.label13,
    color: colors.secondary,
    fontWeight: '600',
  },
  segmentTextSelected: {
    color: colors.background100,
  },
  sourceRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing[2],
  },
  sourceChip: {
    minHeight: 36,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacing[2],
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.full,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[3],
  },
  sourceChipSelected: {
    borderColor: colors.blue700,
    backgroundColor: colors.blue100,
  },
  sourceDot: {
    width: 7,
    height: 7,
    borderRadius: radius.full,
    backgroundColor: colors.gray500,
  },
  sourceDotSelected: {
    backgroundColor: colors.blue700,
  },
  sourceText: {
    ...typography.label13,
    color: colors.secondary,
    fontWeight: '600',
  },
  sourceTextSelected: {
    color: colors.blue700,
  },
  pressed: {
    opacity: 0.7,
  },
});
