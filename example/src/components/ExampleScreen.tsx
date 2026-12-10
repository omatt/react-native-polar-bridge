import type { PropsWithChildren } from 'react';
import { Button, ScrollView, StyleSheet, View } from 'react-native';
import type { ButtonProps } from 'react-native';

export function ExampleScreen({ children }: PropsWithChildren) {
  return (
    <ScrollView style={styles.scroll}>
      <View style={styles.container}>{children}</View>
    </ScrollView>
  );
}

export function ActionButton(props: ButtonProps) {
  return (
    <View style={styles.button}>
      <Button {...props} />
    </View>
  );
}

const styles = StyleSheet.create({
  scroll: { flex: 1, backgroundColor: '#FFF' },
  container: { alignItems: 'center', padding: 20 },
  button: { marginTop: 20, width: '70%' },
});
