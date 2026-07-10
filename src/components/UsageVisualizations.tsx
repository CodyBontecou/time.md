import { useMemo } from 'react';
import { StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import Svg, { Circle, Defs, Line, LinearGradient, Path, Stop } from 'react-native-svg';
import { calculateCost, formatCurrency, formatDuration } from '../domain/cost';
import { colors, radius, spacing, typography, visualizationColors } from '../theme/geist';
import type { CurrencyCode, TrackedTarget, UsagePoint } from '../types';

type UsageVisualizationsProps = {
  currency: CurrencyCode;
  hourlyMinutes: number[];
  hourlyValue: number;
  periodLabel: string;
  points: UsagePoint[];
  targets: TrackedTarget[];
  totalMinutes: number;
  usesHourlyTrend: boolean;
};

type DistributionItem = {
  id: string;
  name: string;
  minutes: number;
  color: string;
};

type ChartPanelProps = {
  index: string;
  title: string;
  subtitle: string;
  children: React.ReactNode;
};

const TREND_WIDTH = 320;
const TREND_HEIGHT = 116;
const TREND_LEFT = 8;
const TREND_RIGHT = 8;
const TREND_TOP = 10;
const TREND_BOTTOM = 106;

function stableColor(value: string): string {
  let hash = 5381;
  for (let index = 0; index < value.length; index += 1) {
    hash = ((hash * 33) ^ value.charCodeAt(index)) >>> 0;
  }
  return visualizationColors.app[hash % visualizationColors.app.length];
}

function hourLabel(hour: number): string {
  if (hour === 0) {
    return '12am';
  }
  if (hour === 12) {
    return '12pm';
  }
  return hour < 12 ? `${hour}am` : `${hour - 12}pm`;
}

function ChartPanel({ index, title, subtitle, children }: ChartPanelProps) {
  return (
    <View style={styles.panel}>
      <View style={styles.panelHeader}>
        <Text style={styles.panelTitle}>{index} / {title}</Text>
        <Text style={styles.panelSubtitle}>{subtitle}</Text>
      </View>
      {children}
    </View>
  );
}

function MetricCard({ accent, label, value, detail }: { accent: string; label: string; value: string; detail: string }) {
  return (
    <View style={styles.metricCard}>
      <View style={styles.metricLabelRow}>
        <View style={[styles.metricSignal, { backgroundColor: accent }]} />
        <Text style={styles.metricLabel}>{label}</Text>
      </View>
      <Text numberOfLines={1} style={styles.metricValue}>{value}</Text>
      <Text numberOfLines={1} style={styles.metricDetail}>{detail}</Text>
    </View>
  );
}

function TrendChart({
  currency,
  hourlyValue,
  periodLabel,
  points,
  totalMinutes,
  usesHourlyTrend,
}: Pick<UsageVisualizationsProps, 'currency' | 'hourlyValue' | 'periodLabel' | 'points' | 'totalMinutes' | 'usesHourlyTrend'>) {
  const normalizedPoints = points.length > 0 ? points : [{ label: 'Today', minutes: 0 }];
  const maxMinutes = Math.max(1, ...normalizedPoints.map((point) => point.minutes));
  const drawableWidth = TREND_WIDTH - TREND_LEFT - TREND_RIGHT;
  const drawableHeight = TREND_BOTTOM - TREND_TOP;
  const pointCoordinates = normalizedPoints.map((point, index) => {
    const x = normalizedPoints.length === 1
      ? TREND_WIDTH / 2
      : TREND_LEFT + (index / (normalizedPoints.length - 1)) * drawableWidth;
    const y = TREND_BOTTOM - (point.minutes / maxMinutes) * drawableHeight;
    return { ...point, x, y };
  });
  const linePath = pointCoordinates
    .map((point, index) => `${index === 0 ? 'M' : 'L'} ${point.x.toFixed(2)} ${point.y.toFixed(2)}`)
    .join(' ');
  const areaPath = pointCoordinates.length > 0
    ? `${linePath} L ${pointCoordinates[pointCoordinates.length - 1].x.toFixed(2)} ${TREND_BOTTOM} L ${pointCoordinates[0].x.toFixed(2)} ${TREND_BOTTOM} Z`
    : '';
  const peakPoint = normalizedPoints.reduce((peak, point) => point.minutes > peak.minutes ? point : peak, normalizedPoints[0]);
  const tickInterval = Math.max(1, Math.ceil((normalizedPoints.length - 1) / 5));
  const tickIndexes = normalizedPoints
    .map((_, index) => index)
    .filter((index) => index === 0 || index === normalizedPoints.length - 1 || index % tickInterval === 0);

  return (
    <View
      accessible
      accessibilityLabel={`${periodLabel} usage trend. Total ${formatDuration(totalMinutes)}. Peak ${peakPoint.label}, ${formatDuration(peakPoint.minutes)}.`}
    >
      <View style={styles.trendSummaryRow}>
        <View>
          <Text style={styles.visualMetric}>{formatDuration(totalMinutes)}</Text>
          <Text style={styles.visualMetricCaption}>{periodLabel.toLowerCase()}</Text>
        </View>
        <View style={styles.trendSummaryRight}>
          <Text style={styles.trendCost}>{formatCurrency(calculateCost(totalMinutes, hourlyValue), currency)}</Text>
          <Text style={styles.visualMetricCaption}>attention cost</Text>
        </View>
      </View>

      <View style={styles.trendCanvas}>
        <Svg width="100%" height={TREND_HEIGHT} viewBox={`0 0 ${TREND_WIDTH} ${TREND_HEIGHT}`}>
          <Defs>
            <LinearGradient id="trendFill" x1="0" y1="0" x2="0" y2="1">
              <Stop offset="0" stopColor={colors.blue700} stopOpacity="0.24" />
              <Stop offset="1" stopColor={colors.blue700} stopOpacity="0.01" />
            </LinearGradient>
          </Defs>
          {[TREND_TOP, (TREND_TOP + TREND_BOTTOM) / 2, TREND_BOTTOM].map((y) => (
            <Line
              key={y}
              x1={TREND_LEFT}
              x2={TREND_WIDTH - TREND_RIGHT}
              y1={y}
              y2={y}
              stroke={colors.gray200}
              strokeDasharray="3 4"
              strokeWidth="1"
            />
          ))}
          {areaPath ? <Path d={areaPath} fill="url(#trendFill)" /> : null}
          {linePath ? <Path d={linePath} fill="none" stroke={colors.blue700} strokeLinecap="round" strokeLinejoin="round" strokeWidth="2.5" /> : null}
          {pointCoordinates.map((point, index) => (
            <Circle
              key={`${point.label}-${index}`}
              cx={point.x}
              cy={point.y}
              fill={index === pointCoordinates.length - 1 ? colors.blue700 : colors.background100}
              r={index === pointCoordinates.length - 1 ? 4 : 2.5}
              stroke={colors.blue700}
              strokeWidth="1.5"
            />
          ))}
        </Svg>
      </View>
      <View style={styles.trendLabels}>
        {tickIndexes.map((index) => {
          const point = normalizedPoints[index];
          return (
            <Text
              key={`${point.label}-${index}`}
              numberOfLines={1}
              style={[styles.trendLabel, index === normalizedPoints.length - 1 ? styles.trendLabelActive : null]}
            >
              {point.label === 'Today' ? 'Now' : point.label}
            </Text>
          );
        })}
      </View>
      <Text style={styles.chartFootnote}>
        {usesHourlyTrend ? 'Mobile hourly peak' : 'Peak bucket'}: {peakPoint.label} · {formatDuration(peakPoint.minutes)}
      </Text>
    </View>
  );
}

function DistributionChart({ targets }: Pick<UsageVisualizationsProps, 'targets'>) {
  const { width: windowWidth } = useWindowDimensions();
  const items = useMemo<DistributionItem[]>(() => {
    const included = targets
      .filter((target) => (target.includedInFilteredTotal ?? target.enabled) && target.minutes > 0)
      .sort((left, right) => right.minutes - left.minutes);
    const leading = included.slice(0, 4).map((target) => ({
      id: target.id,
      name: target.name,
      minutes: target.minutes,
      color: stableColor(target.name),
    }));
    const otherMinutes = included.slice(4).reduce((total, target) => total + target.minutes, 0);
    return otherMinutes > 0
      ? [...leading, { id: '__other', name: 'Other', minutes: otherMinutes, color: visualizationColors.other }]
      : leading;
  }, [targets]);
  const total = items.reduce((sum, item) => sum + item.minutes, 0);
  const size = 132;
  const center = size / 2;
  const radiusValue = 48;
  const strokeWidth = 15;
  const circumference = 2 * Math.PI * radiusValue;
  let offset = 0;

  return (
    <View
      accessible
      accessibilityLabel={items.length > 0
        ? `Usage distribution. ${items.map((item) => `${item.name} ${formatDuration(item.minutes)}`).join(', ')}.`
        : 'Usage distribution. No included activity yet.'}
      style={[styles.distributionLayout, windowWidth < 360 ? styles.distributionLayoutCompact : null]}
    >
      <View style={styles.donutWrap}>
        <Svg width={size} height={size} viewBox={`0 0 ${size} ${size}`}>
          <Circle cx={center} cy={center} fill="none" r={radiusValue} stroke={colors.gray100} strokeWidth={strokeWidth} />
          {items.map((item) => {
            const fraction = total > 0 ? item.minutes / total : 0;
            const segmentLength = fraction * circumference;
            const dashLength = Math.max(0, segmentLength - (items.length > 1 ? 2.5 : 0));
            const dashOffset = -offset;
            offset += segmentLength;
            return (
              <Circle
                key={item.id}
                cx={center}
                cy={center}
                fill="none"
                r={radiusValue}
                stroke={item.color}
                strokeDasharray={`${dashLength} ${circumference - dashLength}`}
                strokeDashoffset={dashOffset}
                strokeWidth={strokeWidth}
                transform={`rotate(-90 ${center} ${center})`}
              />
            );
          })}
        </Svg>
        <View pointerEvents="none" style={styles.donutCenter}>
          <Text style={styles.donutValue}>{formatDuration(total)}</Text>
          <Text style={styles.donutLabel}>included</Text>
        </View>
      </View>

      <View style={styles.legend}>
        {items.length === 0 ? (
          <Text style={styles.emptyText}>Include an app or website to see its share of today.</Text>
        ) : items.map((item) => {
          const percentage = total > 0 ? Math.round((item.minutes / total) * 100) : 0;
          return (
            <View key={item.id} style={styles.legendRow}>
              <View style={[styles.legendDot, { backgroundColor: item.color }]} />
              <Text numberOfLines={1} style={styles.legendName}>{item.name}</Text>
              <Text style={styles.legendValue}>{percentage}%</Text>
            </View>
          );
        })}
      </View>
    </View>
  );
}

function TopUsageChart({ currency, hourlyValue, targets }: Pick<UsageVisualizationsProps, 'currency' | 'hourlyValue' | 'targets'>) {
  const topTargets = targets
    .filter((target) => (target.includedInFilteredTotal ?? target.enabled) && target.minutes > 0)
    .sort((left, right) => right.minutes - left.minutes)
    .slice(0, 5);
  const maxMinutes = Math.max(1, ...topTargets.map((target) => target.minutes));

  if (topTargets.length === 0) {
    return <Text style={styles.emptyText}>Sync Screen Time to build today’s ranked usage chart.</Text>;
  }

  return (
    <View
      accessible
      accessibilityLabel={`Top usage. ${topTargets.map((target) => `${target.name} ${formatDuration(target.minutes)}`).join(', ')}.`}
      style={styles.topList}
    >
      {topTargets.map((target, index) => {
        const color = stableColor(target.name);
        const percentage = Math.round((target.minutes / maxMinutes) * 100);
        return (
          <View key={target.id} style={styles.topRow}>
            <View style={styles.topLabelRow}>
              <Text style={styles.topRank}>{String(index + 1).padStart(2, '0')}</Text>
              <View style={[styles.topColor, { backgroundColor: color }]} />
              <Text numberOfLines={1} style={styles.topName}>{target.name}</Text>
              <Text style={styles.topDuration}>{formatDuration(target.minutes)}</Text>
            </View>
            <View style={styles.topTrack}>
              <View style={[styles.topFill, { backgroundColor: color, width: `${percentage}%` }]} />
            </View>
            <Text style={styles.topCost}>{formatCurrency(calculateCost(target.minutes, hourlyValue), currency)}</Text>
          </View>
        );
      })}
    </View>
  );
}

function HourlyActivity({ hourlyMinutes }: Pick<UsageVisualizationsProps, 'hourlyMinutes'>) {
  const hours = Array.from({ length: 24 }, (_, hour) => Math.max(0, hourlyMinutes[hour] ?? 0));
  const maximum = Math.max(0, ...hours);
  const peakHour = hours.reduce((bestHour, minutes, hour) => minutes > hours[bestHour] ? hour : bestHour, 0);
  const populatedHours = hours.filter((minutes) => minutes > 0).length;

  return (
    <View
      accessible
      accessibilityLabel={maximum > 0
        ? `Hourly activity. Peak at ${hourLabel(peakHour)}, ${formatDuration(hours[peakHour])}. Activity in ${populatedHours} hours.`
        : 'Hourly activity will appear after detailed Screen Time data is available.'}
    >
      <View style={styles.hourlySummary}>
        <View>
          <Text style={styles.visualMetric}>{maximum > 0 ? hourLabel(peakHour) : '—'}</Text>
          <Text style={styles.visualMetricCaption}>peak hour</Text>
        </View>
        <View style={styles.trendSummaryRight}>
          <Text style={styles.hourlyDuration}>{maximum > 0 ? formatDuration(hours[peakHour]) : 'No detail yet'}</Text>
          <Text style={styles.visualMetricCaption}>{populatedHours} active hours</Text>
        </View>
      </View>

      <View style={styles.hourCells}>
        {hours.map((minutes, hour) => {
          const intensity = maximum > 0 ? minutes / maximum : 0;
          const colorIndex = minutes > 0
            ? Math.max(1, Math.min(visualizationColors.heatmap.length - 1, Math.ceil(intensity * (visualizationColors.heatmap.length - 1))))
            : 0;
          return (
            <View
              key={hour}
              style={[
                styles.hourCell,
                { backgroundColor: visualizationColors.heatmap[colorIndex] },
                hour === peakHour && maximum > 0 ? styles.hourCellPeak : null,
              ]}
            />
          );
        })}
      </View>
      <View style={styles.hourLabels}>
        <Text style={styles.hourLabel}>12a</Text>
        <Text style={styles.hourLabel}>6a</Text>
        <Text style={styles.hourLabel}>12p</Text>
        <Text style={styles.hourLabel}>6p</Text>
        <Text style={styles.hourLabel}>11p</Text>
      </View>
      <View style={styles.heatmapLegendRow}>
        <Text style={styles.chartFootnote}>Less</Text>
        <View style={styles.heatmapLegend}>
          {visualizationColors.heatmap.map((color) => <View key={color} style={[styles.heatmapLegendCell, { backgroundColor: color }]} />)}
        </View>
        <Text style={styles.chartFootnote}>More</Text>
      </View>
    </View>
  );
}

export function UsageVisualizations({
  currency,
  hourlyMinutes,
  hourlyValue,
  periodLabel,
  points,
  targets,
  totalMinutes,
  usesHourlyTrend,
}: UsageVisualizationsProps) {
  const includedTargets = targets
    .filter((target) => (target.includedInFilteredTotal ?? target.enabled) && target.minutes > 0)
    .sort((left, right) => right.minutes - left.minutes);
  const topTarget = includedTargets[0];
  const normalizedHours = Array.from({ length: 24 }, (_, hour) => Math.max(0, hourlyMinutes[hour] ?? 0));
  const peakHour = normalizedHours.reduce((bestHour, minutes, hour) => minutes > normalizedHours[bestHour] ? hour : bestHour, 0);
  const peakMinutes = Math.max(0, ...normalizedHours);

  return (
    <View style={styles.container}>
      <View style={styles.metricGrid}>
        <MetricCard
          accent={topTarget ? stableColor(topTarget.name) : colors.gray500}
          label="TOP APP"
          value={topTarget?.name ?? 'No activity'}
          detail={topTarget ? formatDuration(topTarget.minutes) : 'Sync to begin'}
        />
        <MetricCard
          accent={peakMinutes > 0 ? colors.amber700 : colors.gray500}
          label="PEAK HOUR"
          value={peakMinutes > 0 ? hourLabel(peakHour) : '—'}
          detail={peakMinutes > 0 ? formatDuration(peakMinutes) : 'Detailed data'}
        />
      </View>

      <ChartPanel index="01" title="Trend" subtitle={usesHourlyTrend ? 'Hourly mobile activity and attention cost' : `${periodLabel} usage and attention cost`}>
        <TrendChart
          currency={currency}
          hourlyValue={hourlyValue}
          periodLabel={periodLabel}
          points={points}
          totalMinutes={totalMinutes}
          usesHourlyTrend={usesHourlyTrend}
        />
      </ChartPanel>

      <ChartPanel index="02" title="Distribution" subtitle={`Share of included activity · ${periodLabel}`}>
        <DistributionChart targets={targets} />
      </ChartPanel>

      <ChartPanel index="03" title="Top Usage" subtitle={`Largest contributors · ${periodLabel}`}>
        <TopUsageChart currency={currency} hourlyValue={hourlyValue} targets={targets} />
      </ChartPanel>

      <ChartPanel index="04" title="Activity Map" subtitle={`Hourly mobile concentration · ${periodLabel}`}>
        <HourlyActivity hourlyMinutes={hourlyMinutes} />
      </ChartPanel>
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    marginTop: spacing[4],
    gap: spacing[3],
  },
  metricGrid: {
    flexDirection: 'row',
    gap: spacing[3],
  },
  metricCard: {
    flex: 1,
    minWidth: 0,
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.sm,
    backgroundColor: colors.background200,
    padding: spacing[3],
    gap: spacing[1],
  },
  metricLabelRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[2],
  },
  metricSignal: {
    width: 7,
    height: 7,
    borderRadius: radius.full,
  },
  metricLabel: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 10,
    fontWeight: '600',
    letterSpacing: 0.8,
  },
  metricValue: {
    ...typography.heading16,
    color: colors.primary,
  },
  metricDetail: {
    ...typography.label12,
    color: colors.secondary,
    fontVariant: ['tabular-nums'],
  },
  panel: {
    borderWidth: 1,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.sm,
    backgroundColor: colors.background100,
    padding: spacing[4],
    gap: spacing[4],
  },
  panelHeader: {
    gap: 2,
  },
  panelTitle: {
    ...typography.heading14,
    color: colors.secondary,
    letterSpacing: -0.28,
  },
  panelSubtitle: {
    ...typography.label12,
    color: colors.gray800,
  },
  trendSummaryRow: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    justifyContent: 'space-between',
  },
  trendSummaryRight: {
    alignItems: 'flex-end',
  },
  visualMetric: {
    fontSize: 24,
    lineHeight: 28,
    fontWeight: '700',
    color: colors.primary,
    fontVariant: ['tabular-nums'],
    letterSpacing: -0.6,
  },
  visualMetricCaption: {
    ...typography.label12,
    color: colors.gray800,
  },
  trendCost: {
    ...typography.heading16,
    color: colors.blue700,
    fontVariant: ['tabular-nums'],
  },
  trendCanvas: {
    height: TREND_HEIGHT,
    marginHorizontal: -spacing[2],
    marginBottom: -spacing[2],
  },
  trendLabels: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    gap: spacing[1],
  },
  trendLabel: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 10,
    textAlign: 'center',
  },
  trendLabelActive: {
    color: colors.blue700,
    fontWeight: '700',
  },
  chartFootnote: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 10,
    fontVariant: ['tabular-nums'],
  },
  distributionLayout: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[4],
  },
  distributionLayoutCompact: {
    flexDirection: 'column',
    alignItems: 'stretch',
  },
  donutWrap: {
    width: 132,
    height: 132,
    alignSelf: 'center',
    alignItems: 'center',
    justifyContent: 'center',
  },
  donutCenter: {
    ...StyleSheet.absoluteFillObject,
    alignItems: 'center',
    justifyContent: 'center',
  },
  donutValue: {
    ...typography.heading14,
    color: colors.primary,
    fontVariant: ['tabular-nums'],
  },
  donutLabel: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 9,
    textTransform: 'uppercase',
    letterSpacing: 0.5,
  },
  legend: {
    flex: 1,
    minWidth: 0,
    gap: spacing[2],
  },
  legendRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[2],
  },
  legendDot: {
    width: 8,
    height: 8,
    borderRadius: radius.full,
  },
  legendName: {
    flex: 1,
    ...typography.label12,
    color: colors.primary,
  },
  legendValue: {
    ...typography.label12,
    color: colors.secondary,
    fontVariant: ['tabular-nums'],
  },
  emptyText: {
    ...typography.copy13,
    color: colors.secondary,
    paddingVertical: spacing[4],
  },
  topList: {
    gap: spacing[3],
  },
  topRow: {
    gap: spacing[1],
  },
  topLabelRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing[2],
  },
  topRank: {
    width: 20,
    ...typography.label12,
    color: colors.gray800,
    fontVariant: ['tabular-nums'],
  },
  topColor: {
    width: 8,
    height: 8,
    borderRadius: 2,
  },
  topName: {
    flex: 1,
    ...typography.label13,
    color: colors.primary,
    fontWeight: '600',
  },
  topDuration: {
    ...typography.label12,
    color: colors.secondary,
    fontVariant: ['tabular-nums'],
  },
  topTrack: {
    height: 6,
    marginLeft: 28,
    marginRight: 56,
    borderRadius: radius.full,
    backgroundColor: colors.gray100,
    overflow: 'hidden',
  },
  topFill: {
    height: '100%',
    borderRadius: radius.full,
  },
  topCost: {
    position: 'absolute',
    right: 0,
    bottom: -1,
    ...typography.label12,
    color: colors.gray800,
    fontVariant: ['tabular-nums'],
  },
  hourlySummary: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    justifyContent: 'space-between',
    marginBottom: spacing[4],
  },
  hourlyDuration: {
    ...typography.heading14,
    color: colors.blue700,
    fontVariant: ['tabular-nums'],
  },
  hourCells: {
    height: 34,
    flexDirection: 'row',
    alignItems: 'stretch',
    gap: 2,
  },
  hourCell: {
    flex: 1,
    minWidth: 3,
    borderRadius: 2,
  },
  hourCellPeak: {
    borderWidth: 1,
    borderColor: colors.primary,
  },
  hourLabels: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginTop: spacing[2],
  },
  hourLabel: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 9,
  },
  heatmapLegendRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'flex-end',
    gap: spacing[2],
    marginTop: spacing[3],
  },
  heatmapLegend: {
    flexDirection: 'row',
    gap: 2,
  },
  heatmapLegendCell: {
    width: 12,
    height: 8,
    borderRadius: 2,
  },
});
