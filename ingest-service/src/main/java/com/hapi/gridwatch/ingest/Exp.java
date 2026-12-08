package com.hapi.gridwatch.ingest;

import java.util.*;

public class Exp {
    public static int lengthOfLongestSubstring(String s) {
//		lengthOfLongestSubstring("abba");
//		lengthOfLongestSubstring("bbbbb");
//		lengthOfLongestSubstring("");
        if(s.isEmpty()) return 0;
        Set<Character> set = new HashSet<>();
        int max = 0;
        int j = 0;
        for(int i = 0; i < s.length(); i++) {
            while (set.contains(s.charAt(i))) {
                set.remove(s.charAt(j));
                j++;
            }
            set.add(s.charAt(i));
            max = Math.max(max, set.size());
        }

        System.out.println(max);
        return max;
    }

    public static int[][] merge(int[][] intervals) {

        Arrays.sort(intervals,
                (a, b) -> Integer.compare(a[0], b[0]));

        int[][] merged = new int[intervals.length][];
        int index = 0;

        for (int i = 0; i < intervals.length; i++) {

            int start = intervals[i][0];
            int end = intervals[i][1];
            int j = i + 1;

            while (j < intervals.length
                    && end >= intervals[j][0]) {

                end = Math.max(end, intervals[j][1]);
                j++;
            }

            merged[index++] = new int[]{start, end};

            i = j - 1;
        }

        return Arrays.copyOf(merged, index);
    }

    class LRUCache {

        HashMap<Integer, Node> reference = new HashMap<>();

        private static class Node {
            int key;
            int value;
            Node prev;
            Node next;

            public Node(int key, int value) {
                this.key = key;
                this.value = value;
            }
        }

        private final int capacity;

        private Node head;
        private Node tail;

        public LRUCache(int capacity) {
            this.capacity = capacity;
            this.reference = new HashMap<>();
            this.head = null;
            this.tail = null;
        }

        private void removeNode(Node node) {
            if (node.next == null) tail = node.prev;
            if (node.prev == null) head = node.next;
            if (node.prev != null) node.prev.next = node.next;
            if (node.next != null) node.next.prev = node.prev;

        }

        private void addToTail(Node node) {
            node.prev = tail;
            node.next = null;
            if (head == null)
                head = node;
            if (tail != null) tail.next = node;
            tail = node;
        }

        public int get(int key) {
            if (!reference.containsKey(key)) return -1;
            Node node = reference.get(key);
            removeNode(node);
            addToTail(node);
            return node.value;
        }

        public void put(int key, int value) {
            Node node;
            if (reference.containsKey(key)) {
                node = reference.get(key);
                node.value = value;
                removeNode(node);
            }
            else {
                node = new Node(key, value);
                if (reference.size() == capacity){
                    reference.remove(head.key);
                    removeNode(head);
                }
                reference.put(key, node);
            }
            addToTail(node);
        }
    }
}
