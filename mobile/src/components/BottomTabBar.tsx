import Ionicons from '@expo/vector-icons/Ionicons';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { colors, spacing, typography } from '../theme/geist';

export type AppTab = 'overview' | 'activity' | 'data' | 'export' | 'settings';

type BottomTabBarProps = {
  activeTab: AppTab;
  onTabChange: (tab: AppTab) => void;
};

const tabs = [
  { key: 'overview', label: 'Overview', icon: 'stats-chart-outline', activeIcon: 'stats-chart' },
  { key: 'activity', label: 'Activity', icon: 'apps-outline', activeIcon: 'apps' },
  { key: 'data', label: 'Data', icon: 'sync-outline', activeIcon: 'sync' },
  { key: 'export', label: 'Export', icon: 'download-outline', activeIcon: 'download' },
  { key: 'settings', label: 'Settings', icon: 'options-outline', activeIcon: 'options' },
] as const;

export function BottomTabBar({ activeTab, onTabChange }: BottomTabBarProps) {
  return (
    <View accessibilityRole="tablist" style={styles.container}>
      {tabs.map((tab) => {
        const selected = activeTab === tab.key;

        return (
          <Pressable
            key={tab.key}
            accessibilityLabel={tab.label}
            accessibilityRole="tab"
            accessibilityState={{ selected }}
            hitSlop={4}
            onPress={() => onTabChange(tab.key)}
            style={({ pressed }) => [styles.tab, pressed ? styles.tabPressed : null]}
          >
            <View style={[styles.iconContainer, selected ? styles.iconContainerSelected : null]}>
              <Ionicons
                color={selected ? colors.blue700 : colors.gray800}
                name={selected ? tab.activeIcon : tab.icon}
                size={21}
              />
            </View>
            <Text style={[styles.label, selected ? styles.labelSelected : null]}>{tab.label}</Text>
          </Pressable>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    minHeight: 66,
    flexDirection: 'row',
    alignItems: 'center',
    borderTopWidth: StyleSheet.hairlineWidth,
    borderTopColor: colors.grayAlpha200,
    backgroundColor: colors.background100,
    paddingHorizontal: spacing[2],
    paddingTop: spacing[2],
    paddingBottom: spacing[1],
  },
  tab: {
    flex: 1,
    minHeight: 52,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 2,
  },
  tabPressed: {
    opacity: 0.6,
  },
  iconContainer: {
    minWidth: 42,
    height: 28,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: 14,
  },
  iconContainerSelected: {
    backgroundColor: colors.blue100,
  },
  label: {
    ...typography.label12,
    color: colors.gray800,
    fontSize: 10,
    lineHeight: 14,
    fontWeight: '600',
  },
  labelSelected: {
    color: colors.blue700,
  },
});
