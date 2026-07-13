import { Pressable, StyleSheet, View } from 'react-native';
import { colors, radius } from '../theme/geist';

type ToggleProps = {
  value: boolean;
  onValueChange: (nextValue: boolean) => void;
  accessibilityLabel?: string;
};

export function Toggle({ value, onValueChange, accessibilityLabel }: ToggleProps) {
  return (
    <Pressable
      accessibilityLabel={accessibilityLabel}
      accessibilityRole="switch"
      accessibilityState={{ checked: value }}
      onPress={() => onValueChange(!value)}
      style={[styles.track, value ? styles.trackOn : styles.trackOff]}
    >
      <View style={[styles.thumb, value ? styles.thumbOn : styles.thumbOff]} />
    </Pressable>
  );
}

const styles = StyleSheet.create({
  track: {
    width: 42,
    height: 24,
    borderRadius: radius.full,
    padding: 2,
    justifyContent: 'center',
  },
  trackOn: {
    backgroundColor: colors.gray1000,
  },
  trackOff: {
    backgroundColor: colors.gray300,
  },
  thumb: {
    width: 20,
    height: 20,
    borderRadius: radius.full,
    backgroundColor: colors.background100,
  },
  thumbOn: {
    transform: [{ translateX: 18 }],
  },
  thumbOff: {
    transform: [{ translateX: 0 }],
  },
});
