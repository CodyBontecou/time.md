import { Platform } from 'react-native';

export const colors = {
  primary: '#171717',
  secondary: '#4d4d4d',
  tertiary: '#006bff',
  neutral: '#f2f2f2',
  background100: '#ffffff',
  background200: '#fafafa',
  gray100: '#f2f2f2',
  gray200: '#ebebeb',
  gray300: '#e6e6e6',
  gray400: '#eaeaea',
  gray500: '#c9c9c9',
  gray600: '#a8a8a8',
  gray700: '#8f8f8f',
  gray800: '#7d7d7d',
  gray900: '#4d4d4d',
  gray1000: '#171717',
  grayAlpha100: '#0000000d',
  grayAlpha200: '#00000015',
  grayAlpha400: '#00000014',
  grayAlpha500: '#00000036',
  blue100: '#f0f7ff',
  blue700: '#006bff',
  red100: '#ffeeef',
  red700: '#fc0035',
  amber100: '#fff6de',
  amber700: '#ffae00',
  green100: '#ecfdec',
  green700: '#28a948',
  purple100: '#faf0ff',
  purple700: '#a000f8',
  pink100: '#ffe8f6',
  pink700: '#f22782',
  teal100: '#defffb',
  teal700: '#00ac96',
};

export const spacing = {
  1: 4,
  2: 8,
  3: 12,
  4: 16,
  6: 24,
  8: 32,
  10: 40,
  16: 64,
  24: 96,
};

export const radius = {
  sm: 6,
  md: 12,
  lg: 16,
  full: 9999,
};

export const typography = {
  heading32: { fontSize: 32, lineHeight: 40, fontWeight: '600' as const, letterSpacing: -1.28 },
  heading24: { fontSize: 24, lineHeight: 32, fontWeight: '600' as const, letterSpacing: -0.96 },
  heading20: { fontSize: 20, lineHeight: 26, fontWeight: '600' as const, letterSpacing: -0.4 },
  heading16: { fontSize: 16, lineHeight: 24, fontWeight: '600' as const, letterSpacing: -0.32 },
  heading14: { fontSize: 14, lineHeight: 20, fontWeight: '600' as const, letterSpacing: -0.28 },
  label16: { fontSize: 16, lineHeight: 20, fontWeight: '400' as const },
  label14: { fontSize: 14, lineHeight: 20, fontWeight: '400' as const },
  label13: { fontSize: 13, lineHeight: 16, fontWeight: '400' as const },
  label12: { fontSize: 12, lineHeight: 16, fontWeight: '400' as const },
  copy16: { fontSize: 16, lineHeight: 24, fontWeight: '400' as const },
  copy14: { fontSize: 14, lineHeight: 20, fontWeight: '400' as const },
  copy13: { fontSize: 13, lineHeight: 18, fontWeight: '400' as const },
  button14: { fontSize: 14, lineHeight: 20, fontWeight: '500' as const },
};

export const visualizationColors = {
  app: [
    '#006bff',
    '#28a948',
    '#00ac96',
    '#ffae00',
    '#a000f8',
    '#f22782',
    '#fc0035',
    '#0059ec',
    '#279141',
    '#00927f',
    '#aa4d00',
    '#8500d1',
  ],
  other: '#a8a8a8',
  heatmap: ['#f2f2f2', '#e9f4ff', '#cae7ff', '#94ccff', '#48aeff', '#006bff', '#002359'],
};

export const shadows = {
  card: Platform.select({
    ios: {
      shadowColor: '#000000',
      shadowOffset: { width: 0, height: 2 },
      shadowOpacity: 0.04,
      shadowRadius: 2,
    },
    android: { elevation: 2 },
    default: {},
  }),
  modal: Platform.select({
    ios: {
      shadowColor: '#000000',
      shadowOffset: { width: 0, height: 8 },
      shadowOpacity: 0.08,
      shadowRadius: 24,
    },
    android: { elevation: 8 },
    default: {},
  }),
};
