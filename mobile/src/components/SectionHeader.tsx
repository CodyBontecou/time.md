import { StyleSheet, Text, View } from 'react-native';
import { colors, spacing, typography } from '../theme/geist';

type SectionHeaderProps = {
  eyebrow?: string;
  title: string;
  description?: string;
};

export function SectionHeader({ eyebrow, title, description }: SectionHeaderProps) {
  return (
    <View style={styles.wrapper}>
      {eyebrow ? <Text style={styles.eyebrow}>{eyebrow}</Text> : null}
      <Text style={styles.title}>{title}</Text>
      {description ? <Text style={styles.description}>{description}</Text> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  wrapper: {
    gap: spacing[1],
  },
  eyebrow: {
    ...typography.label12,
    color: colors.blue700,
    fontWeight: '600',
    textTransform: 'uppercase',
    letterSpacing: 0.6,
  },
  title: {
    ...typography.heading20,
    color: colors.primary,
  },
  description: {
    ...typography.copy14,
    color: colors.secondary,
  },
});
