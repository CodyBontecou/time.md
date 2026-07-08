import type { PropsWithChildren } from 'react';
import { StyleSheet, View, ViewStyle } from 'react-native';
import { colors, radius, shadows, spacing } from '../theme/geist';

type CardProps = PropsWithChildren<{
  style?: ViewStyle;
}>;

export function Card({ children, style }: CardProps) {
  return <View style={[styles.card, style]}>{children}</View>;
}

const styles = StyleSheet.create({
  card: {
    backgroundColor: colors.background100,
    borderColor: colors.grayAlpha200,
    borderRadius: radius.md,
    borderWidth: 1,
    padding: spacing[6],
    ...shadows.card,
  },
});
